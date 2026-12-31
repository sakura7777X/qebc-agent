//! 把拖进来的东西变成一串任务，并在后台逐个执行。

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::thread::JoinHandle;

use crate::core::{self, Error, KeySet, Task};
use crate::keys::{KeyKind, key_kind};
use crate::platform;

pub const EXT: &str = "qage";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Encrypt,
    Decrypt,
}

#[derive(Debug, Clone)]
pub struct Job {
    pub kind: Kind,
    pub source: PathBuf,
    /// 来自文件夹时，(拖进来的文件夹, 文件夹里的相对位置)。
    pub inside: Option<(PathBuf, PathBuf)>,
    /// 密文写明的密钥组；开头读不出来时没有。
    pub set: Option<KeySet>,
}

impl Job {
    pub fn name(&self) -> String {
        self.source
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default()
    }
}

#[derive(Default)]
pub struct Sorted {
    pub public: Vec<PathBuf>,
    pub private: Vec<PathBuf>,
    pub jobs: Vec<Job>,
    /// 任务来自文件夹，开始前先确认一下数量。
    pub from_folder: bool,
    /// 文件夹里方向相反、这次不处理的文件数。
    pub skipped: usize,
    pub notice: Option<&'static str>,
}

fn has_ext(path: &Path) -> bool {
    path.extension()
        .is_some_and(|e| e.eq_ignore_ascii_case(EXT))
}

fn file_job(source: PathBuf, inside: Option<(PathBuf, PathBuf)>) -> Job {
    let set = core::cipher_info(&source).ok();
    let kind = if set.is_some() || has_ext(&source) {
        Kind::Decrypt
    } else {
        Kind::Encrypt
    };
    Job {
        kind,
        source,
        inside,
        set,
    }
}

/// 列出文件夹里的所有普通文件（不跟随链接）。
fn walk(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut entries: Vec<_> = entries.flatten().collect();
    entries.sort_by_key(|e| e.file_name());
    for e in entries {
        match e.file_type() {
            Ok(t) if t.is_dir() => walk(&e.path(), out),
            Ok(t) if t.is_file() => out.push(e.path()),
            _ => {}
        }
    }
}

pub fn sort(paths: Vec<PathBuf>) -> Sorted {
    let mut s = Sorted::default();
    let mut seen = std::collections::HashSet::new();
    for path in paths {
        if !seen.insert(path.clone()) {
            continue;
        }
        if path.is_dir() {
            let mut files = Vec::new();
            walk(&path, &mut files);
            let kinds: Vec<_> = files.iter().map(|f| key_kind(f)).collect();
            if !files.is_empty() && kinds.iter().all(Option::is_some) {
                // 整个文件夹都是密钥，比如程序自己生成的那种。
                for (f, k) in files.into_iter().zip(kinds) {
                    match k {
                        Some(KeyKind::Public) => s.public.push(f),
                        _ => s.private.push(f),
                    }
                }
                continue;
            }
            let all: Vec<Job> = files
                .into_iter()
                .map(|f| {
                    let rel = f
                        .strip_prefix(&path)
                        .ok()
                        .and_then(Path::parent)
                        .map(Path::to_path_buf)
                        .unwrap_or_default();
                    file_job(f, Some((path.clone(), rel)))
                })
                .collect();
            if all.is_empty() {
                s.notice = Some("文件夹是空的");
                continue;
            }
            // 全是密文才解密；否则加密其余的，已经是密文的跳过。
            let decrypt = all.iter().all(|j| j.kind == Kind::Decrypt);
            let total = all.len();
            let keep: Vec<Job> = all
                .into_iter()
                .filter(|j| decrypt || j.kind == Kind::Encrypt)
                .collect();
            s.skipped += total - keep.len();
            s.from_folder = true;
            s.jobs.extend(keep);
        } else if path.is_file() {
            match key_kind(&path) {
                Some(KeyKind::Public) => s.public.push(path),
                Some(KeyKind::Private) => s.private.push(path),
                None => s.jobs.push(file_job(path, None)),
            }
        } else {
            s.notice = Some("找不到这个文件");
        }
    }
    s
}

/// 成品的文件名：加密加上 .qage，解密去掉它。
fn output_name(job: &Job) -> String {
    let name = job.name();
    match job.kind {
        Kind::Encrypt => format!("{name}.{EXT}"),
        Kind::Decrypt => {
            let cut = name.len().saturating_sub(EXT.len() + 1);
            if cut > 0 && has_ext(&job.source) {
                name[..cut].to_owned()
            } else {
                format!("{name}.decrypted")
            }
        }
    }
}

/// 第 n 个备选名：「照片.jpg.qage」→「照片 (2).jpg.qage」。从不覆盖已有文件。
fn numbered(name: &str, n: u32) -> String {
    if n < 2 {
        return name.to_owned();
    }
    let (body, tail) = match name.strip_suffix(&format!(".{EXT}")) {
        Some(body) => (body, format!(".{EXT}")),
        None => (name, String::new()),
    };
    match body.rfind('.') {
        Some(dot) if dot > 0 => format!("{} ({n}){}{tail}", &body[..dot], &body[dot..]),
        _ => format!("{body} ({n}){tail}"),
    }
}

/// 输出到哪里。
#[derive(Debug, Clone)]
pub enum Place {
    Beside,
    Folder(PathBuf),
}

pub struct Plan {
    pub jobs: Vec<Job>,
    pub place: Place,
    /// 源文件旁边不能存放时改存这里。
    pub fallback: PathBuf,
    pub public: Option<PathBuf>,
    /// 密钥组指纹 → 两把私钥的位置。
    pub private: HashMap<String, [PathBuf; 2]>,
}

#[derive(Debug, Clone)]
pub struct Made {
    pub path: PathBuf,
    pub bytes: u64,
}

#[derive(Debug, Clone)]
pub struct Failed {
    pub name: String,
    pub error: Error,
}

#[derive(Default, Debug)]
pub struct Report {
    pub kind: Option<Kind>,
    pub made: Vec<Made>,
    pub failed: Vec<Failed>,
    pub canceled: bool,
    pub moved_to_fallback: bool,
}

impl Report {
    /// 所有成品共同所在的文件夹；分散在不同盘上时没有。
    pub fn folder(&self) -> Option<&Path> {
        let mut folders = self.made.iter().filter_map(|m| m.path.parent());
        let first = folders.next()?;
        folders
            .try_fold(first, |common, dir| {
                common.ancestors().find(|a| dir.starts_with(a))
            })
            .filter(|d| d.parent().is_some())
    }
}

pub enum Msg {
    Started {
        index: usize,
        name: String,
        kind: Kind,
    },
    Done(Report),
    Generated(core::Result<PathBuf>),
}

pub struct Worker {
    pub rx: Receiver<Msg>,
    pub task: Arc<Task>,
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

impl Worker {
    fn spawn(
        wake: impl Fn() + Send + 'static,
        run: impl FnOnce(&Task, &AtomicBool, &dyn Fn(Msg)) + Send + 'static,
    ) -> Self {
        let (tx, rx): (Sender<Msg>, _) = channel();
        let task = Arc::new(Task::new());
        let stop = Arc::new(AtomicBool::new(false));
        let (t, s) = (task.clone(), stop.clone());
        let thread = std::thread::spawn(move || {
            run(&t, &s, &|m| {
                let _ = tx.send(m);
                wake();
            });
        });
        Self {
            rx,
            task,
            stop,
            thread: Some(thread),
        }
    }

    pub fn cancel(&self) {
        self.stop.store(true, Ordering::Relaxed);
        self.task.cancel();
    }

    /// 取消并等临时文件清理干净。
    pub fn cancel_and_wait(mut self) {
        self.cancel();
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

pub fn start(plan: Plan, wake: impl Fn() + Send + 'static) -> Worker {
    Worker::spawn(wake, move |task, stop, send| {
        send(Msg::Done(run(&plan, task, stop, send)))
    })
}

pub fn generate(parent: PathBuf, wake: impl Fn() + Send + 'static) -> Worker {
    Worker::spawn(wake, move |task, _, send| {
        let made = core::make_dirs(&parent).and_then(|()| task.generate(&parent));
        send(Msg::Generated(made));
    })
}

fn run(plan: &Plan, task: &Task, stop: &AtomicBool, send: &dyn Fn(Msg)) -> Report {
    let mut report = Report {
        kind: plan.jobs.first().map(|j| j.kind),
        ..Default::default()
    };
    if plan.jobs.iter().any(|j| Some(j.kind) != report.kind) {
        report.kind = None;
    }
    let mut folders: HashMap<PathBuf, PathBuf> = HashMap::new();
    let mut storable: HashMap<PathBuf, bool> = HashMap::new();
    for (index, job) in plan.jobs.iter().enumerate() {
        if stop.load(Ordering::Relaxed) {
            report.canceled = true;
            break;
        }
        send(Msg::Started {
            index,
            name: job.name(),
            kind: job.kind,
        });
        match run_one(plan, job, task, &mut folders, &mut storable, &mut report) {
            Ok(path) => {
                let bytes = fs::metadata(&job.source).map(|m| m.len()).unwrap_or(0);
                report.made.push(Made { path, bytes });
            }
            Err(Error::Canceled) => {
                report.canceled = true;
                break;
            }
            Err(error) => report.failed.push(Failed {
                name: job.name(),
                error,
            }),
        }
    }
    report
}

fn run_one(
    plan: &Plan,
    job: &Job,
    task: &Task,
    folders: &mut HashMap<PathBuf, PathBuf>,
    storable: &mut HashMap<PathBuf, bool>,
    report: &mut Report,
) -> core::Result<PathBuf> {
    let beside = job.source.parent().map(Path::to_path_buf);
    let mut base = match (&plan.place, beside) {
        (Place::Beside, Some(dir)) => {
            let ok = *storable
                .entry(dir.clone())
                .or_insert_with(|| platform::can_store(&dir));
            if ok {
                dir
            } else {
                report.moved_to_fallback = true;
                plan.fallback.clone()
            }
        }
        (Place::Folder(dir), _) => dir.clone(),
        (Place::Beside, None) => plan.fallback.clone(),
    };
    // 集中存放时保留文件夹原来的层次；放在源文件旁边就不用了。
    if let Some((root, rel)) = &job.inside
        && !matches!(&plan.place, Place::Beside if job.source.parent() == Some(base.as_path()))
    {
        // 按完整位置区分：两个都叫「照片」的文件夹不能混到一起。
        let top = folders.entry(root.clone()).or_insert_with(|| {
            let name = root
                .file_name()
                .map_or_else(|| "文件夹".into(), |n| n.to_string_lossy().into_owned());
            (1..)
                .map(|n| {
                    base.join(if n < 2 {
                        name.clone()
                    } else {
                        format!("{name} ({n})")
                    })
                })
                .find(|p| fs::symlink_metadata(p).is_err())
                .unwrap()
        });
        base = top.join(rel);
    }
    core::make_dirs(&base)?;

    let name = output_name(job);
    for n in 1..1000 {
        let target = base.join(numbered(&name, n));
        if fs::symlink_metadata(&target).is_ok() {
            continue;
        }
        let result = match job.kind {
            Kind::Encrypt => {
                let public = plan.public.as_ref().ok_or(Error::InvalidKey)?;
                task.encrypt(&job.source, &target, public)
            }
            Kind::Decrypt => {
                let set = job.set.as_ref().ok_or(Error::Decrypt)?;
                let [a, b] = plan
                    .private
                    .get(&set.fingerprint)
                    .ok_or(Error::InvalidKey)?;
                task.decrypt(&job.source, &target, a, b)
            }
        };
        match result {
            Err(Error::Exists) => continue,
            Err(e) => return Err(e),
            Ok(()) => return Ok(target),
        }
    }
    Err(Error::Exists)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture(name: &str) -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../internal/threshold/testdata")
            .join(name)
            .canonicalize()
            .unwrap()
    }

    fn plan(jobs: Vec<Job>, place: Place) -> Plan {
        let set = core::public_info(&fixture("public.qpub")).unwrap();
        Plan {
            jobs,
            place,
            fallback: std::env::temp_dir(),
            public: Some(fixture("public.qpub")),
            private: HashMap::from([(set.fingerprint, [fixture("A.txt"), fixture("C.txt")])]),
        }
    }

    fn finish(plan: Plan) -> Report {
        let w = start(plan, || {});
        loop {
            if let Msg::Done(r) = w.rx.recv().unwrap() {
                return r;
            }
        }
    }

    fn dir() -> (tempfile::TempDir, PathBuf) {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().canonicalize().unwrap();
        (d, p)
    }

    #[test]
    fn shared_folder_of_results() {
        let report = |paths: &[&str]| Report {
            made: paths
                .iter()
                .map(|p| Made {
                    path: PathBuf::from(p),
                    bytes: 1,
                })
                .collect(),
            ..Default::default()
        };
        let folder = |paths: &[&str]| report(paths).folder().map(Path::to_path_buf);
        assert_eq!(
            folder(&["/a/相册/1", "/a/相册/海边/2"]),
            Some("/a/相册".into())
        );
        assert_eq!(folder(&["/a/b/1"]), Some("/a/b".into()));
        assert_eq!(folder(&["/a/1", "/b/2"]), None);
        assert_eq!(folder(&[]), None);
    }

    #[test]
    fn names_never_collide() {
        for (name, want) in [
            ("a.jpg.qage", "a (2).jpg.qage"),
            ("a.jpg", "a (2).jpg"),
            ("说明", "说明 (2)"),
            (".env.qage", ".env (2).qage"),
        ] {
            assert_eq!(numbered(name, 1), name);
            assert_eq!(numbered(name, 2), want);
        }
    }

    #[test]
    fn old_fixture_opens_and_round_trip_never_overwrites() {
        let (_d, d) = dir();
        let old = finish(plan(
            sort(vec![fixture("reference.qage")]).jobs,
            Place::Folder(d.clone()),
        ));
        let want = fs::read(fixture("plaintext.bin")).unwrap();
        assert_eq!(fs::read(&old.made[0].path).unwrap(), want);

        let src = d.join("报告 v1.txt");
        fs::write(&src, b"hello").unwrap();
        for expect in ["报告 v1.txt.qage", "报告 v1 (2).txt.qage"] {
            let r = finish(plan(sort(vec![src.clone()]).jobs, Place::Beside));
            assert_eq!(r.made[0].path, d.join(expect), "{r:?}");
        }
        // 原文件还在，所以解密出来的叫 (2)。
        let r = finish(plan(
            sort(vec![d.join("报告 v1.txt.qage")]).jobs,
            Place::Beside,
        ));
        assert_eq!(r.made[0].path, d.join("报告 v1 (2).txt"));
        assert_eq!(fs::read(&r.made[0].path).unwrap(), b"hello");
        assert_eq!(fs::read(&src).unwrap(), b"hello");
    }

    #[test]
    fn folder_keeps_its_structure() {
        let (_d, d) = dir();
        let src = d.join("资料");
        fs::create_dir_all(src.join("内/层")).unwrap();
        fs::write(src.join("1.txt"), b"1").unwrap();
        fs::write(src.join("内/层/2.txt"), b"2").unwrap();
        fs::copy(fixture("reference.qage"), src.join("旧.qage")).unwrap();
        let out = d.join("out");
        let sorted = sort(vec![src.clone()]);
        assert!(sorted.from_folder && sorted.skipped == 1 && sorted.jobs.len() == 2);
        let r = finish(plan(sorted.jobs, Place::Folder(out.clone())));
        assert!(r.failed.is_empty(), "{r:?}");
        assert!(out.join("资料/内/层/2.txt.qage").is_file());

        let back = d.join("back");
        let sorted = sort(vec![out.join("资料")]);
        assert!(sorted.jobs.iter().all(|j| j.kind == Kind::Decrypt));
        finish(plan(sorted.jobs, Place::Folder(back.clone())));
        assert_eq!(fs::read(back.join("资料/内/层/2.txt")).unwrap(), b"2");
        // 放在源文件旁边时不另建文件夹。
        finish(plan(sort(vec![src.clone()]).jobs, Place::Beside));
        assert!(src.join("内/层/2.txt.qage").is_file());
    }

    #[test]
    fn folders_with_the_same_name_stay_apart() {
        let (_d, d) = dir();
        for year in ["2025", "2026"] {
            fs::create_dir_all(d.join(year).join("照片")).unwrap();
            fs::write(d.join(year).join("照片/1.txt"), year).unwrap();
        }
        let out = d.join("out");
        let sorted = sort(vec![d.join("2025/照片"), d.join("2026/照片")]);
        finish(plan(sorted.jobs, Place::Folder(out.clone())));
        assert!(out.join("照片/1.txt.qage").is_file());
        assert!(out.join("照片 (2)/1.txt.qage").is_file());
    }

    #[cfg(unix)]
    #[test]
    fn folder_name_with_newline() {
        let (_d, d) = dir();
        let odd = d.join("上\n下");
        fs::create_dir(&odd).unwrap();
        assert!(Task::new().generate(&odd).unwrap().is_dir());
    }

    #[test]
    fn damaged_file_leaves_nothing_and_others_continue() {
        let (_d, d) = dir();
        let mut bytes = fs::read(fixture("reference.qage")).unwrap();
        *bytes.last_mut().unwrap() ^= 1;
        fs::write(d.join("坏.qage"), &bytes).unwrap();
        fs::write(d.join("假.qage"), b"not encrypted").unwrap();
        fs::copy(fixture("reference.qage"), d.join("好.qage")).unwrap();
        let out = d.join("out");
        let files = ["坏.qage", "假.qage", "好.qage"]
            .map(|n| d.join(n))
            .to_vec();
        let r = finish(plan(sort(files).jobs, Place::Folder(out.clone())));
        assert_eq!((r.made.len(), r.failed.len()), (1, 2));
        assert!(r.failed.iter().all(|f| f.error == Error::Decrypt));
        assert_eq!(fs::read_dir(out).unwrap().count(), 1);
    }

    #[test]
    fn key_folder_is_recognised() {
        let (_d, d) = dir();
        let made = Task::new().generate(&d).unwrap();
        let s = sort(vec![made]);
        assert_eq!((s.public.len(), s.private.len(), s.jobs.len()), (1, 3, 0));
    }

    #[test]
    fn cancel_cleans_up() {
        let (_d, d) = dir();
        let big = d.join("big.bin");
        fs::File::create(&big).unwrap().set_len(3 << 30).unwrap();
        let out = d.join("out");
        let w = start(
            plan(sort(vec![big]).jobs, Place::Folder(out.clone())),
            || {},
        );
        while w.task.progress().0 == 0 {
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
        w.cancel_and_wait();
        assert_eq!(fs::read_dir(out).unwrap().count(), 0);
    }
}
