use serde::Serialize;
use std::os::unix::process::CommandExt;
use std::{
    collections::HashMap,
    fs::File,
    io::{self, Read},
    os::fd::{AsRawFd, FromRawFd},
    process::{Child, Command},
};

#[derive(Default, Clone, Copy, Debug, PartialEq, Serialize)]
pub struct Bytes {
    pub down: u64,
    pub up: u64,
}
pub type Traffic = HashMap<String, Bytes>;
pub type Processes = HashMap<(i32, String), Bytes>;

// nettop block-buffers pipes. A pseudo-terminal gives us line-buffered
// samples from one long-running process, including sockets closed between ticks.
pub struct Monitor {
    master: File,
    child: Child,
}
impl Drop for Monitor {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}
impl Monitor {
    pub fn start() -> io::Result<Self> {
        let (mut a, mut b) = (-1, -1);
        let (master, slave) = unsafe {
            if libc::openpty(
                &mut a,
                &mut b,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            ) != 0
            {
                return Err(io::Error::last_os_error());
            }
            (File::from_raw_fd(a), File::from_raw_fd(b))
        };
        // Do not let nettop hold its own reader open if the app exits.
        if unsafe { libc::fcntl(master.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC) } < 0 {
            return Err(io::Error::last_os_error());
        }
        let mut command = Command::new("/usr/bin/nettop");
        command
            .args([
                "-n",
                "-t",
                "external",
                "-L",
                "0",
                "-x",
                "-J",
                "interface,state,bytes_in,bytes_out,rtt_avg",
            ])
            // Keep stdin open. On macOS nettop spins on EOF from /dev/null.
            .stdin(slave.try_clone()?)
            .stdout(slave);
        // The kernel sends SIGHUP when the app's master closes, even after SIGKILL.
        // Only async-signal-safe operations are allowed here after fork.
        unsafe {
            command.pre_exec(|| {
                if libc::setsid() < 0 || libc::ioctl(0, libc::TIOCSCTTY.into(), 0) < 0 {
                    return Err(io::Error::last_os_error());
                }
                Ok(())
            });
        }
        let child = command.spawn()?;
        Ok(Self { master, child })
    }
    pub fn sample(&mut self) -> io::Result<crate::flows::Sample> {
        let mut data = Vec::new();
        let mut buf = [0; 16384];
        loop {
            let mut fd = libc::pollfd {
                fd: self.master.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            };
            let n = unsafe { libc::poll(&mut fd, 1, if data.is_empty() { 4000 } else { 75 }) };
            if n < 0 {
                return Err(io::Error::last_os_error());
            }
            if n == 0 {
                break;
            }
            let count = self.master.read(&mut buf)?;
            if count == 0 || data.len() > 8_000_000 {
                return Err(io::Error::other("nettop stopped"));
            }
            data.extend_from_slice(&buf[..count]);
        }
        let s = String::from_utf8_lossy(&data);
        let (_, body) = s
            .rsplit_once(",interface,state,bytes_in,bytes_out,rtt_avg,")
            .ok_or_else(|| io::Error::other("missing nettop header"))?;
        Ok(crate::flows::Sample::read(body))
    }
}
extern "C" {
    fn proc_pidpath(pid: i32, buf: *mut u8, len: u32) -> i32;
}
fn owner(pid: i32, name: &str) -> String {
    let mut buf = [0; 4096];
    let n = unsafe { proc_pidpath(pid, buf.as_mut_ptr(), buf.len() as u32) };
    if n > 0 {
        let path = String::from_utf8_lossy(&buf[..n as usize]);
        if let Some((outer, _)) = path.split_once(".app/") {
            return format!("{outer}.app");
        }
        if let Some(binary) = path.rsplit('/').next() {
            return binary.to_string();
        }
    }
    name.to_owned()
}
#[derive(Default)]
pub struct Meter {
    previous: Processes,
    owners: HashMap<(i32, String), String>,
}
impl Meter {
    pub fn owner_of(&mut self, key: &(i32, String)) -> String {
        self.owners
            .entry(key.clone())
            .or_insert_with(|| owner(key.0, &key.1))
            .clone()
    }
    pub fn update(&mut self, current: Processes, baseline: bool) -> Traffic {
        let mut result = Traffic::new();
        self.owners.retain(|k, _| current.contains_key(k));
        if !baseline {
            for (key, b) in &current {
                // A newly visible socket may already have substantial lifetime traffic.
                let Some(old) = self.previous.get(key) else {
                    continue;
                };
                let down = b.down.saturating_sub(old.down);
                let up = b.up.saturating_sub(old.up);
                if down + up == 0 {
                    continue;
                }
                let app = self
                    .owners
                    .entry(key.clone())
                    .or_insert_with(|| owner(key.0, &key.1));
                let row = result.entry(app.clone()).or_default();
                row.down += down;
                row.up += up;
            }
        }
        self.previous = current;
        result
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn names_and_counters() {
        let sample = crate::flows::Sample::read("Foo, Inc.v2.42,,,100,33,,\nbad,123,");
        assert_eq!(
            sample.processes[&(42, "Foo, Inc.v2".into())],
            Bytes { down: 100, up: 33 }
        );
        assert_eq!(sample.processes.len(), 1);
    }
    #[test]
    fn baseline_reset_exit_and_resume() {
        let mut m = Meter::default();
        let sample = |d, u| HashMap::from([((999999, "test".into()), Bytes { down: d, up: u })]);
        assert!(m.update(sample(700, 90), true).is_empty());
        assert_eq!(
            m.update(sample(720, 4), false)["test"],
            Bytes { down: 20, up: 0 }
        );
        m.update(HashMap::new(), false);
        assert!(m.update(sample(800, 30), false).is_empty());
        assert!(m.update(sample(1000, 60), true).is_empty());
    }
    #[test]
    fn real_samples() {
        let mut m = Monitor::start().unwrap();
        for _ in 0..2 {
            let rows = m.sample().unwrap();
            println!("{} processes", rows.processes.len());
        }
    }
}
