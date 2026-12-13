use crate::events::EventBus;
use rustfft::{num_complex::Complex, FftPlanner};
use serde::{Deserialize, Serialize};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AudioSpectrumFrame {
    pub bars: Vec<f32>,     // 40 normalized bars 0.0..1.0
    pub waveform: Vec<f32>, // 64 normalized samples -1.0..1.0
    pub active: bool,
}

pub struct AudioVisualizer {
    enabled: Arc<AtomicBool>,
    thread: Mutex<Option<JoinHandle<()>>>,
    events: EventBus,
}

impl AudioVisualizer {
    pub fn new(events: EventBus) -> Self {
        Self {
            enabled: Arc::new(AtomicBool::new(false)),
            thread: Mutex::new(None),
            events,
        }
    }

    pub fn set_enabled(&self, on: bool) {
        let prev = self.enabled.swap(on, Ordering::SeqCst);
        if on && !prev {
            let flag = self.enabled.clone();
            let ev = self.events.clone();
            let handle = std::thread::Builder::new()
                .name("keplr-audio-viz".into())
                .spawn(move || {
                    run_visualizer_loop(flag, ev);
                })
                .ok();
            *self.thread.lock().unwrap() = handle;
        } else if !on && prev {
            if let Some(h) = self.thread.lock().unwrap().take() {
                let _ = h.join();
            }
            self.events.emit(
                "audio://spectrum",
                &AudioSpectrumFrame {
                    bars: vec![0.0; 40],
                    waveform: vec![0.0; 64],
                    active: false,
                },
            );
        }
    }
}

impl Drop for AudioVisualizer {
    fn drop(&mut self) {
        self.set_enabled(false);
    }
}

#[cfg(windows)]
fn run_visualizer_loop(enabled: Arc<AtomicBool>, events: EventBus) {
    use windows::Win32::Media::Audio::{
        eConsole, eRender, IAudioCaptureClient, IAudioClient, IMMDeviceEnumerator, MMDeviceEnumerator,
        AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, WAVEFORMATEX,
    };
    use windows::Win32::System::Com::{
        CoCreateInstance, CoInitializeEx, CoTaskMemFree, CoUninitialize, CLSCTX_ALL,
        COINIT_MULTITHREADED,
    };

    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
    }

    let mut planner = FftPlanner::<f32>::new();
    let fft_len = 1024usize;
    let fft = planner.plan_fft_forward(fft_len);
    let mut ring = vec![0.0f32; fft_len];
    let mut ring_pos = 0usize;
    let mut smoothed = vec![0.0f32; 40];

    let setup = unsafe {
        (|| -> anyhow::Result<(IAudioClient, IAudioCaptureClient, u16, u16)> {
            let enumerator: IMMDeviceEnumerator =
                CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
            let device = enumerator.GetDefaultAudioEndpoint(eRender, eConsole)?;
            let client: IAudioClient = device.Activate(CLSCTX_ALL, None)?;
            let fmt_ptr = client.GetMixFormat()?;
            let fmt: WAVEFORMATEX = *fmt_ptr;
            let channels = fmt.nChannels;
            let bits = fmt.wBitsPerSample;
            client.Initialize(
                AUDCLNT_SHAREMODE_SHARED,
                AUDCLNT_STREAMFLAGS_LOOPBACK,
                400_000, // 40ms buffer
                0,
                fmt_ptr,
                None,
            )?;
            CoTaskMemFree(Some(fmt_ptr.cast()));
            let capture: IAudioCaptureClient = client.GetService()?;
            client.Start()?;
            Ok((client, capture, channels, bits))
        })()
    };

    if let Ok((client, capture, channels, bits)) = setup {
        while enabled.load(Ordering::Relaxed) {
            std::thread::sleep(Duration::from_millis(24)); // ~41 FPS smooth visual update
            unsafe {
                while let Ok(pkt_len) = capture.GetNextPacketSize() {
                    if pkt_len == 0 {
                        break;
                    }
                    let mut data_ptr = std::ptr::null_mut();
                    let mut num_frames = 0u32;
                    let mut flags = 0u32;
                    if capture
                        .GetBuffer(&mut data_ptr, &mut num_frames, &mut flags, None, None)
                        .is_err()
                    {
                        break;
                    }
                    let ch = channels.max(1) as usize;
                    let silent = (flags & 2) != 0; // AUDCLNT_BUFFERFLAGS_SILENT
                    if silent || data_ptr.is_null() {
                        for _ in 0..num_frames {
                            ring[ring_pos] = 0.0;
                            ring_pos = (ring_pos + 1) % fft_len;
                        }
                    } else if bits == 32 {
                        let slice = std::slice::from_raw_parts(
                            data_ptr as *const f32,
                            num_frames as usize * ch,
                        );
                        for frame in slice.chunks_exact(ch) {
                            let mono: f32 = frame.iter().sum::<f32>() / ch as f32;
                            ring[ring_pos] = mono.clamp(-1.0, 1.0);
                            ring_pos = (ring_pos + 1) % fft_len;
                        }
                    } else if bits == 16 {
                        let slice = std::slice::from_raw_parts(
                            data_ptr as *const i16,
                            num_frames as usize * ch,
                        );
                        for frame in slice.chunks_exact(ch) {
                            let mono: f32 =
                                frame.iter().map(|&s| s as f32 / 32768.0).sum::<f32>() / ch as f32;
                            ring[ring_pos] = mono.clamp(-1.0, 1.0);
                            ring_pos = (ring_pos + 1) % fft_len;
                        }
                    }
                    let _ = capture.ReleaseBuffer(num_frames);
                }
            }

            // Compute Hann-windowed FFT
            let mut buf: Vec<Complex<f32>> = (0..fft_len)
                .map(|i| {
                    let s = ring[(ring_pos + i) % fft_len];
                    let w = 0.5 * (1.0 - (2.0 * std::f32::consts::PI * i as f32 / (fft_len - 1) as f32).cos());
                    Complex::new(s * w, 0.0)
                })
                .collect();
            fft.process(&mut buf);

            let half = fft_len / 2;
            for (b_idx, bar) in smoothed.iter_mut().enumerate() {
                let lo = ((b_idx as f32 / 40.0).powf(1.8) * (half as f32 * 0.65)) as usize;
                let hi = (((b_idx + 1) as f32 / 40.0).powf(1.8) * (half as f32 * 0.65))
                    .ceil() as usize;
                let hi = hi.max(lo + 1).min(half);
                let mut peak = 0.0f32;
                for k in lo..hi {
                    let mag = buf[k].norm() / (fft_len as f32 * 0.25);
                    if mag > peak {
                        peak = mag;
                    }
                }
                let db_norm = (peak.max(1e-5).log10() * 0.45 + 1.15).clamp(0.0, 1.0);
                *bar = *bar * 0.55 + db_norm * 0.45;
            }

            let step = fft_len / 64;
            let waveform: Vec<f32> = (0..64)
                .map(|i| ring[(ring_pos + i * step) % fft_len])
                .collect();

            events.emit(
                "audio://spectrum",
                &AudioSpectrumFrame {
                    bars: smoothed.clone(),
                    waveform,
                    active: true,
                },
            );
        }
        unsafe {
            let _ = client.Stop();
        }
    }

    unsafe {
        CoUninitialize();
    }
}

#[cfg(not(windows))]
fn run_visualizer_loop(enabled: Arc<AtomicBool>, events: EventBus) {
    while enabled.load(Ordering::Relaxed) {
        std::thread::sleep(Duration::from_millis(60));
        events.emit(
            "audio://spectrum",
            &AudioSpectrumFrame {
                bars: vec![0.0; 40],
                waveform: vec![0.0; 64],
                active: true,
            },
        );
    }
}
