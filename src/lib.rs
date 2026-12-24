mod flows;
mod meter;
static FOCUS: Mutex<String> = Mutex::new(String::new());
/// # Safety
/// The caller supplies a valid null-terminated UTF-8 application key.
#[no_mangle]
pub unsafe extern "C" fn bandly_focus(app: *const c_char) {
    *FOCUS.lock().unwrap() = std::ffi::CStr::from_ptr(app).to_string_lossy().into_owned();
}
use chrono::{Days, Local, NaiveDate, Timelike};
use meter::{Bytes, Meter, Monitor, Traffic};
use rusqlite::{params, Connection, Result};
use std::{
    ffi::{c_char, CString},
    sync::{
        atomic::{AtomicBool, Ordering},
        Mutex,
    },
    thread,
    time::{Duration, SystemTime},
};

static VISIBLE: AtomicBool = AtomicBool::new(false);
#[no_mangle]
pub extern "C" fn bandly_visible(visible: bool) {
    VISIBLE.store(visible, Ordering::Relaxed);
}
static STOP: AtomicBool = AtomicBool::new(false);
static FRAME: Mutex<Option<CString>> = Mutex::new(None);
static WORKER: Mutex<Option<thread::JoinHandle<()>>> = Mutex::new(None);

fn open() -> Result<Connection> {
    let path = std::path::PathBuf::from(std::env::var_os("HOME").unwrap_or_default())
        .join("Library/Application Support/Bandly");
    std::fs::create_dir_all(&path).map_err(|_| rusqlite::Error::InvalidPath(path.clone()))?;
    let db = Connection::open(path.join("usage.sqlite"))?;
    db.busy_timeout(Duration::from_millis(300))?;
    db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;
 CREATE TABLE IF NOT EXISTS usage(day TEXT,hour INTEGER,app TEXT,down INTEGER,up INTEGER,PRIMARY KEY(day,hour,app)) WITHOUT ROWID;")?;
    Ok(db)
}
fn record(
    db: &mut Connection,
    date: NaiveDate,
    hour: u32,
    rows: &Traffic,
    prune: bool,
) -> Result<()> {
    let tx = db.transaction()?;
    if prune {
        tx.execute(
            "DELETE FROM usage WHERE day < ?",
            [(date - Days::new(29)).to_string()],
        )?;
    }
    let day = date.to_string();
    for (app, b) in rows {
        tx.prepare_cached("INSERT INTO usage VALUES(?,?,?,?,?) ON CONFLICT(day,hour,app) DO UPDATE SET down=down+excluded.down,up=up+excluded.up")?.execute(params![day,hour,app,b.down,b.up])?;
    }
    tx.commit()
}
#[derive(serde::Serialize)]
struct Bucket {
    app: String,
    age: i64,
    hour: u32,
    bytes: Bytes,
}
fn history(db: &Connection, date: NaiveDate) -> Result<Vec<Bucket>> {
    let mut q=db.prepare_cached("SELECT app,CAST(julianday(?1)-julianday(day) AS INTEGER),CASE WHEN day >= date(?1,'-1 day') THEN hour ELSE 0 END AS slot,SUM(down),SUM(up) FROM usage WHERE day BETWEEN ?2 AND ?1 GROUP BY day,slot,app")?;
    let data = q.query_map(
        params![date.to_string(), (date - Days::new(29)).to_string()],
        |r| {
            Ok(Bucket {
                app: r.get(0)?,
                age: r.get(1)?,
                hour: r.get(2)?,
                bytes: Bytes {
                    down: r.get(3)?,
                    up: r.get(4)?,
                },
            })
        },
    )?;
    data.collect()
}

fn run() {
    let mut db = open().ok();
    let mut last_date = None;
    let mut monitor = None;
    let mut meter = Meter::default();
    let mut tracker = flows::Tracker::default();
    let mut last = None;
    let mut seq = 0u64;

    while !STOP.load(Ordering::Relaxed) {
        if monitor.is_none() {
            monitor = Monitor::start().ok();
        }
        let sample = monitor.as_mut().and_then(|m| m.sample().ok());
        let now = SystemTime::now();
        let elapsed = last
            .and_then(|t| now.duration_since(t).ok())
            .map_or(0., |d| d.as_secs_f64());
        let online = sample.is_some();
        let reset = !(0.25..=5.).contains(&elapsed);
        let mut snapshot = sample.unwrap_or_default();
        tracker.update(
            &mut snapshot,
            &mut meter,
            reset,
            elapsed,
            now.duration_since(SystemTime::UNIX_EPOCH)
                .unwrap_or_default()
                .as_secs(),
        );
        let live = meter.update(snapshot.processes, reset);
        last = online.then_some(now);
        let local = Local::now();
        let date = local.date_naive();
        let prune = last_date != Some(date);
        if db.is_none() && seq.is_multiple_of(10) {
            db = open().ok();
        }
        let mut saved = db.is_some();
        let mut totals = None;
        if let Some(conn) = db.as_mut() {
            if prune || !live.is_empty() {
                if record(conn, date, local.hour(), &live, prune).is_ok() {
                    last_date = Some(date);
                } else {
                    saved = false;
                    last_date = None;
                }
            }
            if VISIBLE.load(Ordering::Relaxed) {
                totals = history(conn, date).ok();
                saved &= totals.is_some();
            }
        }
        seq += 1;
        let focus = FOCUS.lock().unwrap().clone();
        let details = if !focus.is_empty() && VISIBLE.load(Ordering::Relaxed) {
            Some(tracker.view(&focus))
        } else {
            None
        };
        let frame = serde_json::json!({"newPeers":tracker.new_peers(),"focus":focus,"details":details,"connected":tracker.apps(),"seq":seq,"online":online,"saved":saved,"seconds":if reset{1.}else{elapsed},"reset":reset,"live":live,"history":totals});
        *FRAME.lock().unwrap() = CString::new(frame.to_string()).ok();
        if !online {
            monitor = None;
            thread::sleep(Duration::from_secs(1));
        }
    }
}
#[no_mangle]
pub extern "C" fn bandly_start() {
    let mut slot = WORKER.lock().unwrap();
    if slot.is_none() {
        STOP.store(false, Ordering::Relaxed);
        *slot = Some(thread::spawn(run));
    }
}
#[no_mangle]
pub extern "C" fn bandly_frame() -> *mut c_char {
    FRAME
        .lock()
        .unwrap()
        .take()
        .map_or(std::ptr::null_mut(), CString::into_raw)
}
/// # Safety
/// Pass only a non-null pointer from bandly_frame, exactly once.
#[no_mangle]
pub unsafe extern "C" fn bandly_free(ptr: *mut c_char) {
    drop(CString::from_raw(ptr))
}
#[no_mangle]
pub extern "C" fn bandly_stop() {
    STOP.store(true, Ordering::Relaxed);
    if let Some(worker) = WORKER.lock().unwrap().take() {
        let _ = worker.join();
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn hourly_rollup_and_retention() {
        let mut db = Connection::open_in_memory().unwrap();
        db.execute_batch("CREATE TABLE usage(day TEXT,hour INTEGER,app TEXT,down INTEGER,up INTEGER,PRIMARY KEY(day,hour,app))").unwrap();
        let day = Local::now().date_naive();
        let rows = Traffic::from([("A".into(), Bytes { down: 10, up: 3 })]);
        for age in [30, 29, 0, 0] {
            record(&mut db, day - Days::new(age), 10, &rows, true).unwrap();
        }
        let result = history(&db, day).unwrap();
        assert_eq!(result.len(), 2);
        assert_eq!(result.iter().find(|r| r.age == 0).unwrap().bytes.down, 20);
        assert_eq!(
            db.query_row("SELECT count(*) FROM usage", [], |r| r.get::<_, u32>(0))
                .unwrap(),
            2
        );
    }
}
