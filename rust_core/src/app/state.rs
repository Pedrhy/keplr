use crate::app::paths::AppPaths;
use crate::audio::equalizer::EqualizerState;
use crate::audio::visualizer::AudioVisualizer;
use crate::database::Database;
use crate::events::EventBus;
use crate::iptv::EpgStore;
use crate::library::MediaLibraryManager;
use crate::playback::engine::MpvEngine;
use crate::playback::theme_audio::ThemeAudioPlayer;
use crate::playlist::store::PlaylistStore;
use crate::plugins::PluginManager;
use crate::recording::RecordingManager;
use crate::settings::SettingsStore;
use crate::shortcuts::ShortcutManager;
use crate::streaming::StreamStore;
use crate::themes::ThemeAndLayoutManager;
use crate::thumbnails::ThumbnailService;
use crate::updates::UpdateService;
use std::collections::HashMap;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex, RwLock};
use tokio::runtime::Runtime;

pub struct AppCore {
    pub rt: Runtime,
    pub events: EventBus,
    pub paths: AppPaths,
    pub db: Database,
    pub settings: SettingsStore,
    pub theme_layout: ThemeAndLayoutManager,
    pub shortcuts: ShortcutManager,
    pub mpv: Arc<MpvEngine>,
    pub theme_audio: ThemeAudioPlayer,
    pub playlists: PlaylistStore,
    pub epg: EpgStore,
    pub streams: StreamStore,
    pub recording: RecordingManager,
    pub thumbnails: ThumbnailService,
    pub library: MediaLibraryManager,
    pub plugins: PluginManager,
    pub updates: UpdateService,
    pub visualizer: Arc<AudioVisualizer>,
    pub equalizer: Arc<RwLock<EqualizerState>>,
    pub import_cancels: Arc<Mutex<HashMap<String, Arc<AtomicBool>>>>,
}

impl AppCore {
    pub fn initialize() -> anyhow::Result<Arc<Self>> {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .thread_name("keplr-tokio")
            .build()?;

        let events = EventBus::new();
        let paths = AppPaths::initialize();
        let db = Database::open(&paths.database_path)?;
        let settings = SettingsStore::load_or_create(&paths.settings_path)?;
        let theme_id = settings.get_str("appearance.themeId", "keplr-dark");
        let layout_id = settings.get_str("appearance.layoutId", "standard");
        let theme_layout = ThemeAndLayoutManager::initialize(
            &paths.themes_dir,
            &paths.layouts_dir,
            &theme_id,
            &layout_id,
        );
        let shortcuts = ShortcutManager::load_or_create(&paths.shortcuts_path);

        let mpv = MpvEngine::start(events.clone(), db.clone(), settings.clone(), paths.clone())?;
        let playlists = PlaylistStore::new(db.clone());
        let epg = EpgStore::new(db.clone());
        let streams = StreamStore::new(db.clone());
        let recording = RecordingManager::new(events.clone(), rt.handle().clone(), settings.clone(), paths.clone());
        let thumbnails = ThumbnailService::new(paths.clone(), settings.clone());
        let library = MediaLibraryManager::new(
            events.clone(),
            rt.handle().clone(),
            db.clone(),
            settings.clone(),
            paths.clone(),
            thumbnails.clone(),
        );
        let plugins = PluginManager::initialize(&paths.plugins_dir, db.clone(), theme_layout.clone());
        let updates = UpdateService::new(events.clone(), paths.clone(), settings.clone());
        let visualizer = Arc::new(AudioVisualizer::new(events.clone()));
        let theme_audio = ThemeAudioPlayer::new();

        if settings.get_bool("library.scanOnStartup", false) {
            let _ = library.start_scan();
        }

        Ok(Arc::new(Self {
            rt,
            events,
            paths,
            db,
            settings,
            theme_layout,
            shortcuts,
            mpv,
            theme_audio,
            playlists,
            epg,
            streams,
            recording,
            thumbnails,
            library,
            plugins,
            updates,
            visualizer,
            equalizer: Arc::new(RwLock::new(EqualizerState::default())),
            import_cancels: Arc::new(Mutex::new(HashMap::new())),
        }))
    }

    pub fn shutdown(&self) {
        self.events.clear_sink();
        self.visualizer.set_enabled(false);
        self.theme_audio.shutdown();
        self.mpv.shutdown();
    }
}
