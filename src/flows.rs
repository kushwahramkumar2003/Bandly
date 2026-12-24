use crate::meter::{Bytes, Processes};
use serde::Serialize;
use std::collections::HashMap;
use std::net::IpAddr;

type Process = (i32, String);
#[derive(Default)]
struct Socket {
    bytes: Bytes,
    interface: String,
    state: String,
    rtt: Option<f64>,
}
#[derive(Default)]
pub struct Sample {
    pub processes: Processes,
    sockets: HashMap<(Process, String), Socket>,
}
impl Sample {
    pub fn read(body: &str) -> Self {
        let mut sample = Self::default();
        let mut parent: Option<Process> = None;
        for line in body.lines().map(str::trim).filter(|l| !l.is_empty()) {
            // Split from the right because a process name may itself contain commas.
            let mut cols = line.strip_suffix(',').unwrap_or(line).rsplitn(6, ',');
            let Some(rtt) = cols.next() else { continue };
            let Some(up) = cols.next().and_then(|s| s.parse().ok()) else {
                continue;
            };
            let Some(down) = cols.next().and_then(|s| s.parse().ok()) else {
                continue;
            };
            let (Some(state), Some(interface), Some(label)) =
                (cols.next(), cols.next(), cols.next())
            else {
                continue;
            };
            let bytes = Bytes { down, up };
            if label.contains("<->") {
                let Some(process) = &parent else { continue };
                let rtt = rtt
                    .strip_suffix(" ms")
                    .and_then(|s| s.parse::<f64>().ok())
                    .filter(|v| v.is_finite() && *v > 0.);
                sample.sockets.insert(
                    (process.clone(), label.into()),
                    Socket {
                        bytes,
                        interface: interface.into(),
                        state: state.into(),
                        rtt,
                    },
                );
            } else {
                parent = label
                    .rsplit_once('.')
                    .and_then(|(name, pid)| Some((pid.parse().ok()?, name.to_owned())));
                if let Some(key) = &parent {
                    sample.processes.insert(key.clone(), bytes);
                }
            }
        }
        sample
    }
}
#[derive(Clone, Hash, Eq, PartialEq, Serialize, Debug)]
struct Key {
    app: String,
    pid: i32,
    process: String,
    proto: String,
    host: String,
    port: u16,
}
fn destination(socket: &str) -> Option<(&'static str, String, u16)> {
    let (kind, addr) = socket.split_once(' ')?;
    let proto = match kind {
        "tcp4" | "tcp6" => "TCP",
        // QUIC uses UDP at the socket filter boundary.
        "udp4" | "udp6" | "quic4" | "quic6" => "UDP",
        _ => return None,
    };
    let (_, remote) = addr.split_once("<->")?;
    let (ip, port) = remote.rsplit_once(if kind.ends_with('6') { '.' } else { ':' })?;
    let ip = ip.parse::<IpAddr>().ok()?;
    let port = port.parse().ok()?;
    if ip.is_unspecified() || port == 0 {
        return None;
    }
    Some((proto, ip.to_string(), port))
}
#[derive(Default, Serialize)]
struct Stats {
    delta: Bytes,
    total: Bytes,
    active: usize,
    seen: u64,
    last: u64,
    peak: f64,
    first: u64,
    interfaces: std::collections::BTreeSet<String>,
    states: std::collections::BTreeSet<String>,
    quic: bool,
    rtt: Option<f64>,
    #[serde(skip)]
    measured: usize,
    #[serde(skip)]
    newly_active: bool,
}
#[derive(Default)]
pub struct Tracker {
    previous: HashMap<(Process, String), Socket>,
    entries: HashMap<Key, Stats>,
}
impl Tracker {
    pub fn update(
        &mut self,
        sample: &mut Sample,
        meter: &mut crate::meter::Meter,
        reset: bool,
        seconds: f64,
        now: u64,
    ) {
        for row in self.entries.values_mut() {
            row.newly_active = row.active == 0;
            row.delta = Bytes::default();
            row.active = 0;
        }
        for (id, info) in &sample.sockets {
            let b = info.bytes;
            let ((pid, name), socket) = id;
            let Some((proto, host, port)) = destination(socket) else {
                continue;
            };
            let app = meter.owner_of(&id.0);
            let key = Key {
                app,
                pid: *pid,
                process: name.clone(),
                proto: proto.into(),
                host,
                port,
            };
            let row = self.entries.entry(key).or_default();
            if row.first == 0 {
                row.newly_active = true;
                row.first = now;
            }
            if row.active == 0 {
                row.interfaces.clear();
                row.states.clear();
                row.measured = 0;
                row.rtt = None;
                row.quic = false;
            }
            if !info.interface.is_empty() {
                row.interfaces.insert(info.interface.clone());
            }
            if !info.state.is_empty() {
                row.states.insert(info.state.clone());
            }
            row.quic |= socket.starts_with("quic");
            if let Some(v) = info.rtt {
                row.measured += 1;
                let mean = row.rtt.unwrap_or_default();
                row.rtt = Some(mean + (v - mean) / row.measured as f64);
            }
            row.last = now;
            row.active += 1;
            let old = self.previous.get(id);
            if old.is_none() {
                row.seen += 1;
            }
            if !reset {
                let prev = old.map(|s| s.bytes).unwrap_or_default();
                row.delta.down += b.down.saturating_sub(prev.down);
                row.delta.up += b.up.saturating_sub(prev.up);
            }
        }
        for row in self.entries.values_mut().filter(|r| r.active > 0) {
            row.total.down += row.delta.down;
            row.total.up += row.delta.up;
            row.peak = row
                .peak
                .max((row.delta.down + row.delta.up) as f64 / seconds.max(0.25));
        }
        if self.entries.len() > 4096 {
            let mut oldest: Vec<_> = self
                .entries
                .iter()
                .map(|(k, r)| ((r.active > 0, r.last), k.clone()))
                .collect();
            oldest.sort_unstable_by_key(|e| e.0);
            for (_, key) in oldest.into_iter().take(self.entries.len() - 4096) {
                self.entries.remove(&key);
            }
        }
        self.previous = std::mem::take(&mut sample.sockets);
    }
    pub fn view(&self, app: &str) -> serde_json::Value {
        self.entries
            .iter()
            .filter(|(k, _)| k.app == app)
            .map(|(k, r)| serde_json::json!({"key":k,"stats":r}))
            .collect()
    }
    pub fn new_peers(&self) -> serde_json::Value {
        self.entries
            .iter()
            .filter(|(_, stats)| stats.active > 0 && stats.newly_active)
            .map(|(key, _)| serde_json::json!(key))
            .collect()
    }
    pub fn apps(&self) -> std::collections::HashSet<&str> {
        self.entries
            .iter()
            .filter(|(_, r)| r.active > 0)
            .map(|(k, _)| k.app.as_str())
            .collect()
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn parse_peers() {
        assert_eq!(
            destination("tcp6 ::1.456<->2001:db8::1.443"),
            Some(("TCP", "2001:db8::1".into(), 443))
        );
        assert_eq!(
            destination("quic4 10.0.0.1:123<->192.0.2.1:443"),
            Some(("UDP", "192.0.2.1".into(), 443))
        );
        assert!(destination("udp4 *:53<->*:*").is_none());
        assert!(destination("tcp4 1.2.3.4:5<->bad:443").is_none());
    }
    #[test]
    fn socket_deltas_and_grouping() {
        let mut meter = crate::meter::Meter::default();
        let mut tracker = Tracker::default();
        let mut sample = Sample::read(
            "Test.999999,,,200,12,,\ntcp4 1.1.1.1:1<->2.2.2.2:80,en0,Established,200,12,43.20 ms,",
        );
        tracker.update(&mut sample, &mut meter, true, 1., 1);
        assert_eq!(tracker.entries.values().next().unwrap().total.down, 0);
        let mut changed=Sample::read("Test.999999,,,240,24,,\ntcp4 1.1.1.1:1<->2.2.2.2:80,en0,Established,220,22,43.20 ms,\ntcp4 1.1.1.1:2<->2.2.2.2:80,en0,Established,20,2,43.20 ms,\nOther.999998,,,20,2,,\nudp4 1.1.1.1:2<->2.2.2.2:80,en0,Established,20,2,43.20 ms,");
        tracker.update(&mut changed, &mut meter, false, 2., 3);
        assert_eq!(tracker.entries.len(), 2);
        assert_eq!(tracker.new_peers().as_array().unwrap().len(), 1);
        let row = tracker.view("Test");
        assert_eq!(row[0]["stats"]["total"]["down"], 40);
        assert_eq!(row[0]["stats"]["peak"], 26.);
        assert_eq!(row[0]["stats"]["rtt"], 43.2);
        assert_eq!(row[0]["stats"]["interfaces"][0], "en0");
        assert_eq!(row[0]["stats"]["active"], 2);
        tracker.update(&mut Sample::default(), &mut meter, false, 1., 4);
        assert!(tracker.apps().is_empty());
        assert_eq!(tracker.view("Test")[0]["stats"]["delta"]["down"], 0);
    }
}
