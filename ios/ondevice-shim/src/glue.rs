//! idevice-specific glue, written against idevice 0.1.68 (pinned in Cargo.toml).
//!
//! Call sequence mirrors idevice's own `tools/src/location_simulation.rs`:
//!   CoreDeviceProxy::connect(provider) -> tunnel_info().server_rsd_port
//!   -> create_software_tunnel() -> to_async_handle() -> adapter.connect(rsd_port)
//!   -> RsdHandshake::new(stream) -> RemoteServerClient::connect_rsd(&mut adapter, &mut handshake)
//!   -> read_message(0) -> LocationSimulationClient::new(&mut remote) -> set(lat, lon) / clear()
//! That tool re-sends the coordinate every 5 s while it runs; lib.rs does the same.
//!
//! Transport: LocalDevVPN routes 10.7.0.1 back into this iPhone, so a TcpProvider
//! aimed at 10.7.0.1 reaches the phone's own lockdownd (port 62078) using the
//! pairing record exported once from a computer.
//!
//! Not compiled in the environment this was written in (no crates.io access).
//! If a signature moved in a newer idevice, fix it here; the C ABI does not change.
//! iOS 26.4+ replaced lockdown-paired CoreDeviceProxy with RPPairing; this file
//! covers iOS 17.4 – 26.3.

use std::net::IpAddr;

use idevice::{
    core_device_proxy::CoreDeviceProxy,
    dvt::{location_simulation::LocationSimulationClient, remote_server::RemoteServerClient},
    lockdown::LockdownClient,
    mobile_image_mounter::ImageMounter,
    pairing_file::PairingFile,
    provider::TcpProvider,
    rsd::RsdHandshake,
    tcp::handle::AdapterHandle,
    IdeviceService, ReadWrite, RsdService,
};

fn provider(pairing_path: &str, host: &str) -> Result<TcpProvider, String> {
    let pairing_file = PairingFile::read_from_file(pairing_path).map_err(|e| format!("pairing file: {e}"))?;
    let addr: IpAddr = host.parse().map_err(|e| format!("tunnel address: {e}"))?;
    Ok(TcpProvider { addr, scope_id: None, pairing_file, label: "meridian".into() })
}

/// Mounts the personalized Developer Disk Image unless one is already mounted.
/// Returns Ok(true) if it mounted now, Ok(false) if it was already mounted.
/// The image stays mounted until the iPhone restarts.
pub async fn mount_ddi(
    pairing_path: &str,
    host: &str,
    image: Vec<u8>,
    trust_cache: Vec<u8>,
    build_manifest: Vec<u8>,
) -> Result<bool, String> {
    let p = provider(pairing_path, host)?;
    let mut mounter = ImageMounter::connect(&p).await.map_err(|e| hint(format!("image mounter: {e}")))?;
    let mounted = mounter.copy_devices().await.map_err(|e| format!("list images: {e}"))?;
    if !mounted.is_empty() {
        return Ok(false);
    }

    let mut lockdown = LockdownClient::connect(&p).await.map_err(|e| hint(format!("lockdown: {e}")))?;
    lockdown.start_session(&p.pairing_file).await.map_err(|e| format!("lockdown session (pairing file from another computer/old?): {e}"))?;
    let chip_id = lockdown
        .get_value(Some("UniqueChipID"), None)
        .await
        .map_err(|e| format!("UniqueChipID: {e}"))?
        .as_unsigned_integer()
        .ok_or("UniqueChipID missing")?;

    mounter
        .mount_personalized(&p, image, trust_cache, &build_manifest, None, chip_id)
        .await
        .map_err(|e| format!("mount DDI (needs internet for Apple signing): {e}"))?;
    Ok(true)
}

pub struct Session {
    // Field order matters for drop order: the DVT client before the tunnel it runs on.
    remote: RemoteServerClient<Box<dyn ReadWrite>>,
    _adapter: AdapterHandle,
    pub current: Option<(f64, f64)>,
}

impl Session {
    pub async fn connect(pairing_path: &str, host: &str) -> Result<Self, String> {
        let p = provider(pairing_path, host)?;

        let proxy = CoreDeviceProxy::connect(&p).await.map_err(|e| hint(format!("CoreDeviceProxy: {e}")))?;
        let rsd_port = proxy.tunnel_info().server_rsd_port;
        let adapter = proxy.create_software_tunnel().map_err(|e| format!("tunnel: {e}"))?;
        let mut adapter = adapter.to_async_handle();

        let stream = adapter.connect(rsd_port).await.map_err(|e| format!("RSD connect: {e}"))?;
        let mut handshake = RsdHandshake::new(stream).await.map_err(|e| format!("RSD handshake: {e}"))?;

        let mut remote = RemoteServerClient::connect_rsd(&mut adapter, &mut handshake)
            .await
            .map_err(|e| format!("developer services: {e} (Developer Disk Image mounted?)"))?;
        remote.read_message(0).await.map_err(|e| format!("DVT hello: {e}"))?;

        Ok(Self { remote, _adapter: adapter, current: None })
    }

    pub async fn set(&mut self, lat: f64, lon: f64) -> Result<(), String> {
        let mut loc = LocationSimulationClient::new(&mut self.remote).await.map_err(|e| format!("location channel: {e}"))?;
        loc.set(lat, lon).await.map_err(|e| format!("set location: {e}"))?;
        self.current = Some((lat, lon));
        Ok(())
    }

    pub async fn clear(&mut self) -> Result<(), String> {
        let mut loc = LocationSimulationClient::new(&mut self.remote).await.map_err(|e| format!("location channel: {e}"))?;
        loc.clear().await.map_err(|e| format!("clear location: {e}"))?;
        self.current = None;
        Ok(())
    }
}

fn hint(msg: String) -> String {
    format!("{msg}. Check: LocalDevVPN (or WireGuard, on Wi-Fi) connected, Developer Mode on, and the pairing file is from this iPhone.")
}
