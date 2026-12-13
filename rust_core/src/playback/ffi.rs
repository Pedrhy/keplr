#![allow(non_camel_case_types, dead_code)]

use serde_json::{Map, Value};
use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_double, c_int, c_void};

#[repr(C)]
pub struct mpv_handle {
    _private: [u8; 0],
}

pub type mpv_format = c_int;
pub const MPV_FORMAT_NONE: mpv_format = 0;
pub const MPV_FORMAT_STRING: mpv_format = 1;
pub const MPV_FORMAT_OSD_STRING: mpv_format = 2;
pub const MPV_FORMAT_FLAG: mpv_format = 3;
pub const MPV_FORMAT_INT64: mpv_format = 4;
pub const MPV_FORMAT_DOUBLE: mpv_format = 5;
pub const MPV_FORMAT_NODE: mpv_format = 6;
pub const MPV_FORMAT_NODE_ARRAY: mpv_format = 7;
pub const MPV_FORMAT_NODE_MAP: mpv_format = 8;
pub const MPV_FORMAT_BYTE_ARRAY: mpv_format = 9;

pub type mpv_event_id = c_int;
pub const MPV_EVENT_NONE: mpv_event_id = 0;
pub const MPV_EVENT_SHUTDOWN: mpv_event_id = 1;
pub const MPV_EVENT_LOG_MESSAGE: mpv_event_id = 2;
pub const MPV_EVENT_START_FILE: mpv_event_id = 6;
pub const MPV_EVENT_END_FILE: mpv_event_id = 7;
pub const MPV_EVENT_FILE_LOADED: mpv_event_id = 8;
pub const MPV_EVENT_VIDEO_RECONFIG: mpv_event_id = 17;
pub const MPV_EVENT_AUDIO_RECONFIG: mpv_event_id = 18;
pub const MPV_EVENT_SEEK: mpv_event_id = 20;
pub const MPV_EVENT_PLAYBACK_RESTART: mpv_event_id = 21;
pub const MPV_EVENT_PROPERTY_CHANGE: mpv_event_id = 22;
pub const MPV_EVENT_QUEUE_OVERFLOW: mpv_event_id = 24;

pub const MPV_END_FILE_REASON_EOF: c_int = 0;
pub const MPV_END_FILE_REASON_STOP: c_int = 2;
pub const MPV_END_FILE_REASON_QUIT: c_int = 3;
pub const MPV_END_FILE_REASON_ERROR: c_int = 4;
pub const MPV_END_FILE_REASON_REDIRECT: c_int = 5;

#[repr(C)]
#[derive(Copy, Clone)]
pub union mpv_node_u {
    pub string: *mut c_char,
    pub flag: c_int,
    pub int64: i64,
    pub double_: c_double,
    pub list: *mut mpv_node_list,
    pub ba: *mut mpv_byte_array,
}

#[repr(C)]
#[derive(Copy, Clone)]
pub struct mpv_node {
    pub u: mpv_node_u,
    pub format: mpv_format,
}

#[repr(C)]
pub struct mpv_node_list {
    pub num: c_int,
    pub values: *mut mpv_node,
    pub keys: *mut *mut c_char,
}

#[repr(C)]
pub struct mpv_byte_array {
    pub data: *mut c_void,
    pub size: usize,
}

#[repr(C)]
pub struct mpv_event {
    pub event_id: mpv_event_id,
    pub error: c_int,
    pub reply_userdata: u64,
    pub data: *mut c_void,
}

#[repr(C)]
pub struct mpv_event_property {
    pub name: *const c_char,
    pub format: mpv_format,
    pub data: *mut c_void,
}

#[repr(C)]
pub struct mpv_event_end_file {
    pub reason: c_int,
    pub error: c_int,
    pub playlist_entry_id: i64,
    pub playlist_insert_id: i64,
    pub playlist_insert_num_entries: c_int,
}

#[repr(C)]
pub struct mpv_event_log_message {
    pub prefix: *const c_char,
    pub level: *const c_char,
    pub text: *const c_char,
    pub log_level: c_int,
}

extern "C" {
    pub fn setlocale(category: c_int, locale: *const c_char) -> *mut c_char;

    pub fn mpv_client_api_version() -> u32;
    pub fn mpv_error_string(error: c_int) -> *const c_char;
    pub fn mpv_free(data: *mut c_void);
    pub fn mpv_free_node_contents(node: *mut mpv_node);

    pub fn mpv_create() -> *mut mpv_handle;
    pub fn mpv_initialize(ctx: *mut mpv_handle) -> c_int;
    pub fn mpv_terminate_destroy(ctx: *mut mpv_handle);

    pub fn mpv_set_option(ctx: *mut mpv_handle, name: *const c_char, format: mpv_format, data: *mut c_void) -> c_int;
    pub fn mpv_set_option_string(ctx: *mut mpv_handle, name: *const c_char, data: *const c_char) -> c_int;

    pub fn mpv_command(ctx: *mut mpv_handle, args: *const *const c_char) -> c_int;
    pub fn mpv_command_async(ctx: *mut mpv_handle, reply_userdata: u64, args: *const *const c_char) -> c_int;

    pub fn mpv_set_property(ctx: *mut mpv_handle, name: *const c_char, format: mpv_format, data: *mut c_void) -> c_int;
    pub fn mpv_set_property_string(ctx: *mut mpv_handle, name: *const c_char, data: *const c_char) -> c_int;
    pub fn mpv_get_property(ctx: *mut mpv_handle, name: *const c_char, format: mpv_format, data: *mut c_void) -> c_int;
    pub fn mpv_get_property_string(ctx: *mut mpv_handle, name: *const c_char) -> *mut c_char;

    pub fn mpv_observe_property(mpv: *mut mpv_handle, reply_userdata: u64, name: *const c_char, format: mpv_format) -> c_int;
    pub fn mpv_wait_event(ctx: *mut mpv_handle, timeout: c_double) -> *mut mpv_event;
    pub fn mpv_wakeup(ctx: *mut mpv_handle);
    pub fn mpv_request_log_messages(ctx: *mut mpv_handle, min_level: *const c_char) -> c_int;
}

pub fn cstr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr) }.to_string_lossy().into_owned()
}

pub fn error_to_string(code: c_int) -> String {
    unsafe { cstr_to_string(mpv_error_string(code)) }
}

pub unsafe fn mpv_node_to_json(node: &mpv_node) -> Value {
    match node.format {
        MPV_FORMAT_NONE => Value::Null,
        MPV_FORMAT_STRING => Value::String(cstr_to_string(node.u.string)),
        MPV_FORMAT_FLAG => Value::Bool(node.u.flag != 0),
        MPV_FORMAT_INT64 => Value::Number(node.u.int64.into()),
        MPV_FORMAT_DOUBLE => serde_json::Number::from_f64(node.u.double_)
            .map(Value::Number)
            .unwrap_or(Value::Null),
        MPV_FORMAT_NODE_ARRAY => {
            if node.u.list.is_null() {
                return Value::Array(Vec::new());
            }
            let list = &*node.u.list;
            let count = list.num.max(0) as usize;
            let mut arr = Vec::with_capacity(count);
            for i in 0..count {
                arr.push(mpv_node_to_json(&*list.values.add(i)));
            }
            Value::Array(arr)
        }
        MPV_FORMAT_NODE_MAP => {
            if node.u.list.is_null() {
                return Value::Object(Map::new());
            }
            let list = &*node.u.list;
            let count = list.num.max(0) as usize;
            let mut map = Map::with_capacity(count);
            for i in 0..count {
                let key = cstr_to_string(*list.keys.add(i));
                let val = mpv_node_to_json(&*list.values.add(i));
                map.insert(key, val);
            }
            Value::Object(map)
        }
        _ => Value::Null,
    }
}

pub fn set_option_str(ctx: *mut mpv_handle, name: &str, val: &str) -> Result<(), String> {
    let c_name = CString::new(name).map_err(|e| e.to_string())?;
    let c_val = CString::new(val).map_err(|e| e.to_string())?;
    let rc = unsafe { mpv_set_option_string(ctx, c_name.as_ptr(), c_val.as_ptr()) };
    if rc < 0 {
        Err(format!("mpv_set_option_string({name}) failed: {}", error_to_string(rc)))
    } else {
        Ok(())
    }
}

pub fn set_property_str(ctx: *mut mpv_handle, name: &str, val: &str) -> Result<(), String> {
    let c_name = CString::new(name).map_err(|e| e.to_string())?;
    let c_val = CString::new(val).map_err(|e| e.to_string())?;
    let rc = unsafe { mpv_set_property_string(ctx, c_name.as_ptr(), c_val.as_ptr()) };
    if rc < 0 {
        Err(format!("mpv_set_property_string({name}) failed: {}", error_to_string(rc)))
    } else {
        Ok(())
    }
}

pub fn set_property_flag(ctx: *mut mpv_handle, name: &str, val: bool) -> Result<(), String> {
    let c_name = CString::new(name).map_err(|e| e.to_string())?;
    let mut flag: c_int = if val { 1 } else { 0 };
    let rc = unsafe { mpv_set_property(ctx, c_name.as_ptr(), MPV_FORMAT_FLAG, (&mut flag as *mut c_int).cast()) };
    if rc < 0 {
        Err(format!("mpv_set_property_flag({name}) failed: {}", error_to_string(rc)))
    } else {
        Ok(())
    }
}

pub fn set_property_f64(ctx: *mut mpv_handle, name: &str, mut val: f64) -> Result<(), String> {
    let c_name = CString::new(name).map_err(|e| e.to_string())?;
    let rc = unsafe { mpv_set_property(ctx, c_name.as_ptr(), MPV_FORMAT_DOUBLE, (&mut val as *mut f64).cast()) };
    if rc < 0 {
        Err(format!("mpv_set_property_f64({name}) failed: {}", error_to_string(rc)))
    } else {
        Ok(())
    }
}

pub fn set_property_i64(ctx: *mut mpv_handle, name: &str, mut val: i64) -> Result<(), String> {
    let c_name = CString::new(name).map_err(|e| e.to_string())?;
    let rc = unsafe { mpv_set_property(ctx, c_name.as_ptr(), MPV_FORMAT_INT64, (&mut val as *mut i64).cast()) };
    if rc < 0 {
        Err(format!("mpv_set_property_i64({name}) failed: {}", error_to_string(rc)))
    } else {
        Ok(())
    }
}

pub fn get_property_str(ctx: *mut mpv_handle, name: &str) -> Option<String> {
    let c_name = CString::new(name).ok()?;
    let ptr = unsafe { mpv_get_property_string(ctx, c_name.as_ptr()) };
    if ptr.is_null() {
        return None;
    }
    let s = cstr_to_string(ptr);
    unsafe { mpv_free(ptr.cast()) };
    Some(s)
}

pub fn get_property_f64(ctx: *mut mpv_handle, name: &str) -> Option<f64> {
    let c_name = CString::new(name).ok()?;
    let mut val: f64 = 0.0;
    let rc = unsafe { mpv_get_property(ctx, c_name.as_ptr(), MPV_FORMAT_DOUBLE, (&mut val as *mut f64).cast()) };
    if rc >= 0 { Some(val) } else { None }
}

pub fn get_property_flag(ctx: *mut mpv_handle, name: &str) -> Option<bool> {
    let c_name = CString::new(name).ok()?;
    let mut val: c_int = 0;
    let rc = unsafe { mpv_get_property(ctx, c_name.as_ptr(), MPV_FORMAT_FLAG, (&mut val as *mut c_int).cast()) };
    if rc >= 0 { Some(val != 0) } else { None }
}

pub fn command_sync(ctx: *mut mpv_handle, args: &[&str]) -> Result<(), String> {
    let cstrings: Vec<CString> = args
        .iter()
        .map(|s| CString::new(*s))
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| e.to_string())?;
    let mut ptrs: Vec<*const c_char> = cstrings.iter().map(|c| c.as_ptr()).collect();
    ptrs.push(std::ptr::null());
    let rc = unsafe { mpv_command(ctx, ptrs.as_ptr()) };
    if rc < 0 {
        Err(format!("mpv_command({:?}) failed: {}", args, error_to_string(rc)))
    } else {
        Ok(())
    }
}

pub fn command_async(ctx: *mut mpv_handle, args: &[&str]) -> Result<(), String> {
    let cstrings: Vec<CString> = args
        .iter()
        .map(|s| CString::new(*s))
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| e.to_string())?;
    let mut ptrs: Vec<*const c_char> = cstrings.iter().map(|c| c.as_ptr()).collect();
    ptrs.push(std::ptr::null());
    let rc = unsafe { mpv_command_async(ctx, 0, ptrs.as_ptr()) };
    if rc < 0 {
        Err(format!("mpv_command_async({:?}) failed: {}", args, error_to_string(rc)))
    } else {
        Ok(())
    }
}
