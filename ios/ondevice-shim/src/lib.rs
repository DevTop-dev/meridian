//! C ABI for Meridian's on-device backend. See Meridian/Backends/OnDevice/meridian_ondevice.h.
//! No idevice-specific code here; all of that lives in glue.rs.

use std::ffi::{c_char, CStr, CString};
use std::sync::Arc;
use std::time::Duration;

use once_cell::sync::Lazy;
use tokio::{runtime::Runtime, sync::Mutex};

mod glue;

static RT: Lazy<Runtime> = Lazy::new(|| {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("tokio runtime")
});

type Shared = Arc<Mutex<Option<glue::Session>>>;
static SESSION: Lazy<Shared> = Lazy::new(|| {
    let s: Shared = Arc::new(Mutex::new(None));
    // Keep-alive: re-send the active coordinate every 4 s, as idevice's own tool
    // does, so the simulation survives as long as the app process runs.
    let ka = s.clone();
    RT.spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_secs(4)).await;
            let mut g = ka.lock().await;
            let Some(sess) = g.as_mut() else { continue };
            let Some((lat, lon)) = sess.current else { continue };
            if sess.set(lat, lon).await.is_err() {
                *g = None; // tunnel died (VPN off, phone locked too long); app reconnects
            }
        }
    });
    s
});

fn set_err(err: *mut *mut c_char, msg: impl Into<String>) {
    if !err.is_null() {
        let s = CString::new(msg.into().replace('\0', " ")).unwrap_or_default();
        unsafe { *err = s.into_raw() };
    }
}

fn cstr<'a>(p: *const c_char) -> Option<&'a str> {
    if p.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(p) }.to_str().ok()
}

#[no_mangle]
pub extern "C" fn mrd_mount_ddi(
    pairing_path: *const c_char,
    host: *const c_char,
    image_path: *const c_char,
    trust_cache_path: *const c_char,
    build_manifest_path: *const c_char,
    err: *mut *mut c_char,
) -> i32 {
    let (Some(pp), Some(h), Some(ip), Some(tp), Some(mp)) =
        (cstr(pairing_path), cstr(host), cstr(image_path), cstr(trust_cache_path), cstr(build_manifest_path))
    else {
        set_err(err, "invalid arguments");
        return -1;
    };
    let read = |p: &str| std::fs::read(p).map_err(|e| format!("read {p}: {e}"));
    let files = (|| Ok::<_, String>((read(ip)?, read(tp)?, read(mp)?)))();
    let (image, tc, manifest) = match files {
        Ok(f) => f,
        Err(e) => {
            set_err(err, e);
            return -1;
        }
    };
    match RT.block_on(glue::mount_ddi(pp, h, image, tc, manifest)) {
        Ok(true) => 0,  // mounted now
        Ok(false) => 1, // already mounted
        Err(e) => {
            set_err(err, e);
            -2
        }
    }
}

#[no_mangle]
pub extern "C" fn mrd_connect(pairing_path: *const c_char, host: *const c_char, err: *mut *mut c_char) -> i32 {
    let (Some(path), Some(host)) = (cstr(pairing_path), cstr(host)) else {
        set_err(err, "invalid arguments");
        return -1;
    };
    RT.block_on(async {
        let mut g = SESSION.lock().await;
        let keep = g.as_ref().and_then(|s| s.current);
        *g = None;
        match glue::Session::connect(path, host).await {
            Ok(mut s) => {
                if let Some((lat, lon)) = keep {
                    let _ = s.set(lat, lon).await; // restore after a reconnect
                }
                *g = Some(s);
                0
            }
            Err(e) => {
                set_err(err, e);
                -2
            }
        }
    })
}

#[no_mangle]
pub extern "C" fn mrd_location_set(lat: f64, lon: f64, err: *mut *mut c_char) -> i32 {
    if !(-90.0..=90.0).contains(&lat) || !(-180.0..=180.0).contains(&lon) {
        set_err(err, "coordinate out of range");
        return -1;
    }
    RT.block_on(async {
        let mut g = SESSION.lock().await;
        let Some(s) = g.as_mut() else {
            set_err(err, "not connected");
            return -3;
        };
        match s.set(lat, lon).await {
            Ok(()) => 0,
            Err(e) => {
                *g = None;
                set_err(err, e);
                -2
            }
        }
    })
}

#[no_mangle]
pub extern "C" fn mrd_location_clear(err: *mut *mut c_char) -> i32 {
    RT.block_on(async {
        let mut g = SESSION.lock().await;
        let Some(s) = g.as_mut() else {
            set_err(err, "not connected");
            return -3;
        };
        match s.clear().await {
            Ok(()) => 0,
            Err(e) => {
                *g = None;
                set_err(err, e);
                -2
            }
        }
    })
}

#[no_mangle]
pub extern "C" fn mrd_is_connected() -> i32 {
    RT.block_on(async { SESSION.lock().await.is_some() as i32 })
}

#[no_mangle]
pub extern "C" fn mrd_disconnect() {
    RT.block_on(async {
        *SESSION.lock().await = None;
    })
}

#[no_mangle]
pub extern "C" fn mrd_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe { drop(CString::from_raw(s)) };
    }
}
