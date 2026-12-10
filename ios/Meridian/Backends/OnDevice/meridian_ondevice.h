// meridian_ondevice.h
//
// Stable C contract between the Swift app and the on-device tunnel shim.
// The shim (see ../../../ondevice-shim/) is a tiny Rust static library built on
// the MIT-licensed `idevice` crate. It connects, over the LocalDevVPN loopback
// interface, to this iPhone's own developer services using a pairing file, then
// drives DVT location simulation – the same service Xcode uses.
//
// Keeping our own 5-function contract means the Swift code does not change when
// idevice's FFI changes between releases (it did for iOS 26.4 / RPPairing).
//
// All functions return 0 on success. On failure they return a negative code and,
// if `err` is non-NULL, set *err to a heap string the caller frees with
// mrd_free_string().

#ifndef MERIDIAN_ONDEVICE_H
#define MERIDIAN_ONDEVICE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Connect to the device's developer services.
/// pairing_path: path to the pairing file (lockdown .plist / .mobiledevicepairing,
///               or an RPPairing file for iOS 26.4+), stored in the app sandbox.
/// host:         loopback tunnel address, normally "10.7.0.1".
int32_t mrd_connect(const char *pairing_path, const char *host, char **err);

/// Mount the personalized Developer Disk Image (needed after every iPhone restart).
/// The three files come from Apple's Xcode DDI (Meridian downloads them once).
/// Returns 0 = mounted now, 1 = was already mounted, <0 = error.
int32_t mrd_mount_ddi(const char *pairing_path, const char *host,
                      const char *image_path, const char *trust_cache_path,
                      const char *build_manifest_path, char **err);

/// Simulate a coordinate system-wide. The library re-sends it every few seconds
/// while the app runs, so keep the app alive (background location) while active.
int32_t mrd_location_set(double latitude, double longitude, char **err);

/// Stop simulation and return to real positioning.
int32_t mrd_location_clear(char **err);

/// 1 if the tunnel and DVT channel are alive, 0 otherwise.
int32_t mrd_is_connected(void);

void mrd_disconnect(void);
void mrd_free_string(char *s);

#ifdef __cplusplus
}
#endif

#endif
