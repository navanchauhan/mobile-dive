// Resolve only an exact, unambiguous display name on the already paired device.
// No identifiers supplied by the remote party. No app list crosses the FFI or
// outlives the session: names are read once, kept here and matched here.
use super::*;
use idevice::{core_device::AppServiceClient, installation_proxy::InstallationProxyClient};
use plist::Value;

/// An app the owner could open, as (normalized label, identifier, folder).
type Named = (String, String, String);

fn normalized(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase()
}
fn listed(entries: Vec<Value>) -> Vec<Named> {
    let mut all = Vec::new();
    for app in entries {
        let Some(d)=app.as_dictionary() else {continue};
        let get = |k: &str| d.get(k).and_then(Value::as_string);
        let Some(id)=get("CFBundleIdentifier") else {continue};
        if !matches!(get("ApplicationType"),Some("System"|"User")) ||
           d.get("IsHidden").and_then(Value::as_boolean)==Some(true) ||
           d.get("IsAppClip").and_then(Value::as_boolean)==Some(true) ||
           d.get("SBAppTags").and_then(Value::as_array).is_some_and(|a|a.iter().any(|s|s.as_string()==Some("hidden"))) ||
           get("CFBundlePackageType").is_some_and(|t|t!="APPL") {continue}
        let Some(label)=get("CFBundleDisplayName").filter(|s|!s.is_empty()).or_else(||get("CFBundleName")) else {continue};
        if id.is_empty() || id.len()>255 {continue}
        all.push((normalized(label),id.to_string(),get("Path").unwrap_or_default().to_string()));
    }
    all
}
fn resolve(apps: &[Named], requested: &str) -> Option<String> {
    let wanted = normalized(requested);
    if wanted.is_empty() || wanted.len()>240 {return None}
    let mut found = None;
    for (label,id,_) in apps {
        if *label!=wanted {continue}
        if found.is_some_and(|name: &String| name!=id) {return None}
        found=Some(id);
    }
    found.cloned()
}
/// What a running program belongs to.
#[derive(Debug, PartialEq)]
enum Place { Home, App(String) }
/// `path` is the program's own file. An app's extensions count as the app.
fn place(apps: &[Named], path: &str) -> Option<Place> {
    // System paths may or may not say that they are on the private volume.
    fn plain(path: &str) -> &str {
        if path.starts_with("/private/") {&path[8..]} else {path}
    }
    if plain(path)=="/System/Library/CoreServices/SpringBoard.app/SpringBoard" {return Some(Place::Home)}
    if !path.starts_with('/') || path.split('/').any(|part|matches!(part,"."|"..")) {return None}
    let mut found = None;
    for (_,id,folder) in apps {
        let base = plain(folder).trim_end_matches('/');
        if !base.ends_with(".app") || !plain(path).strip_prefix(base).is_some_and(|rest|rest.starts_with('/') && rest.len()>1) {continue}
        if found.is_some_and(|other|other!=id) {return None}
        found=Some(id);
    }
    found.cloned().map(Place::App)
}
// Only an explicit lookup retries an unavailable read. A successful list,
// including an empty one, is definitive. Leave time for activation inside
// the 4.5 s navigation deadline. Never retry the activation itself.
fn requested_list(mut read: impl FnMut(u64) -> Option<Vec<Named>>) -> Option<Vec<Named>> {
    read(2200).or_else(|| read(1000))
}

/// The session's list, and when it was read.
pub struct FlightNames(Mutex<Option<(Instant, Vec<Named>)>>);

/// A name that isn't in the list may belong to an app installed since.
const STALE: Duration = Duration::from_secs(20);

/// Asks one service without holding the device, so inputs go on meanwhile.
fn ask<T: Send, F: std::future::Future<Output = Option<T>>>(device: &RRDevice, budget_ms: u64, work: impl FnOnce(AdapterHandle, RsdHandshake) -> F + Send) -> Option<T> {
    with_room(||{
        let (handle,handshake,stop)={
            let link=device.link.lock().unwrap_or_else(|e|e.into_inner());
            (link.handle.clone(),link.handshake.clone(),Stop(link.stop.0))
        };
        device.runtime.block_on(async {
            if stop.raised() {return Err("cancelled".into())}
            let work=tokio::time::timeout(Duration::from_millis(budget_ms),work(handle,handshake));
            let ended=async {while !stop.raised() {tokio::time::sleep(Duration::from_millis(40)).await}};
            tokio::select! {
                answer=work => answer.ok().flatten().ok_or_else(||"unavailable".to_string()),
                ()=ended => Err("cancelled".into()),
            }
        })
    }).ok()
}
fn fetch(device: &RRDevice, budget_ms: u64) -> Option<Vec<Named>> {
    ask(device,budget_ms,|mut handle,mut handshake| async move {
        let mut service=InstallationProxyClient::connect_rsd(&mut handle,&mut handshake).await.ok()?;
        let fields=["CFBundleIdentifier","CFBundleName","CFBundleDisplayName","ApplicationType","CFBundlePackageType","IsHidden","IsAppClip","SBAppTags","Path"];
        let mut opts=plist::Dictionary::new();
        opts.insert("ApplicationType".into(),Value::String("Any".into()));
        opts.insert("ReturnAttributes".into(),Value::Array(fields.into_iter().map(|s|Value::String(s.into())).collect()));
        Some(listed(service.browse(Some(Value::Dictionary(opts))).await.ok()?))
    })
}
/// The file a process runs. Only the one asked for is looked at.
fn program(device: &RRDevice, pid: u32) -> Option<String> {
    ask(device,1500,|mut handle,mut handshake| async move {
        let mut apps=AppServiceClient::connect_rsd(&mut handle,&mut handshake).await.ok()?;
        let all=apps.list_processes().await.ok()?;
        file_path(&all.into_iter().find(|p|p.pid==pid)?.executable_url?.relative)
    })
}

#[no_mangle]
pub extern "C" fn flight_names_new()->*mut FlightNames {Box::into_raw(Box::new(FlightNames(Mutex::new(None))))}
/// # Safety
/// Single owner, called only once, with no lookup under way.
#[no_mangle]
pub unsafe extern "C" fn flight_names_free(names:*mut FlightNames){
    if !names.is_null(){drop(unsafe{Box::from_raw(names)});}
}
/// Reads the list ahead of the first request. True when it is ready.
/// # Safety
/// Both handles are live.
#[no_mangle]
pub unsafe extern "C" fn flight_names_load(names:*mut FlightNames, device:*mut RRDevice)->bool {
    let (Some(names),Some(device))=(unsafe{names.as_ref()},unsafe{device.as_ref()}) else {return false};
    let mut kept=names.0.lock().unwrap_or_else(|e|e.into_inner());
    if kept.is_none() {*kept=fetch(device,2200).map(|list|(Instant::now(),list));}
    kept.is_some()
}
/// # Safety
/// Both handles are live. Name is a NUL-terminated label.
/// The caller frees the sole matching identifier with rr_string_free.
#[no_mangle]
pub unsafe extern "C" fn flight_resolve_application(names:*mut FlightNames, device:*mut RRDevice, name:*const c_char)->*mut c_char {
    let (Some(names),Some(device))=(unsafe{names.as_ref()},unsafe{device.as_ref()}) else {return std::ptr::null_mut()};
    if name.is_null(){return std::ptr::null_mut()}
    let Ok(name)=unsafe{CStr::from_ptr(name)}.to_str() else {return std::ptr::null_mut()};
    let mut kept=names.0.lock().unwrap_or_else(|e|e.into_inner());
    let known=kept.as_ref().and_then(|(_,list)|resolve(list,name));
    let found=known.or_else(||{
        if kept.as_ref().is_some_and(|(read,_)|read.elapsed()<STALE) {return None}
        let list=requested_list(|budget| fetch(device,budget))?;
        *kept=Some((Instant::now(),list));
        resolve(&kept.as_ref()?.1,name)
    });
    found.map(c_string).unwrap_or(std::ptr::null_mut())
}
/// Read-only PID lookup. Never issue input from the lookup queue.
/// # Safety
/// Both handles are live. The caller frees the answer with rr_string_free.
#[no_mangle]
pub unsafe extern "C" fn flight_application_for_pid(names:*mut FlightNames, device:*mut RRDevice, pid:i32)->*mut c_char {
    let (Some(list),Some(link))=(unsafe{names.as_ref()},unsafe{device.as_ref()}) else {return std::ptr::null_mut()};
    let found=u32::try_from(pid).ok().and_then(|pid|program(link,pid)).and_then(|path|{
        let mut kept=list.0.lock().unwrap_or_else(|e|e.into_inner());
        if kept.is_none() {*kept=fetch(link,2200).map(|apps|(Instant::now(),apps));}
        place(kept.as_ref().map_or(&[],|(_,apps)|apps.as_slice()),&path)
    });
    match found {
        Some(Place::App(id)) => c_string(id),
        Some(Place::Home) | None => std::ptr::null_mut(),
    }
}
