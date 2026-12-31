//! 应用状态：接收文件、找密钥、启动任务、切换界面。

use std::collections::HashMap;
use std::path::PathBuf;
use std::time::Duration;

use eframe::egui::{self, Key, Modifiers, ViewportCommand};

use crate::core::{Error, KeySet};
use crate::jobs::{self, Job, Kind, Msg, Place, Plan, Report, Worker};
use crate::keys::Keys;
use crate::settings::{self, Output, Root, Settings};
use crate::ui::{Layout, screens, theme};
use crate::{paste, platform};

pub enum Need {
    Public,
    Private { set: KeySet, have: [bool; 3] },
}

pub struct Pending {
    pub jobs: Vec<Job>,
    pub skipped: usize,
    pub confirm: bool,
}

impl Pending {
    /// 确认页的标题、说明和按钮。加密和解密混在一起时要说清楚。
    pub fn question(&self) -> (String, String, &'static str) {
        let total = self.jobs.len();
        let decrypt = self.jobs.iter().filter(|j| j.kind == Kind::Decrypt).count();
        let encrypt = total - decrypt;
        let (verb, go) = match (encrypt, decrypt) {
            (_, 0) => ("加密", "开始加密"),
            (0, _) => ("解密", "开始解密"),
            _ => ("处理", "开始"),
        };
        let mut note = Vec::new();
        if encrypt > 0 && decrypt > 0 {
            note.push(format!("{encrypt} 个加密，{decrypt} 个解密"));
        }
        if self.skipped > 0 {
            note.push(format!("另有 {} 个已经是 .qage，会跳过", self.skipped));
        }
        if note.is_empty() {
            note.push("原文件不会改动".into());
        }
        (format!("{verb}这 {total} 个文件？"), note.join("；"), go)
    }
}

pub struct Working {
    pub index: usize,
    pub total: usize,
    pub name: String,
    pub kind: Kind,
    /// 正在生成密钥，没有进度。
    pub generating: bool,
    pub canceling: bool,
}

pub enum Screen {
    Home,
    Need(Pending, Need),
    Confirm(Pending),
    ConfirmNewKeys,
    Working(Working),
    Done(Report),
    Generated(PathBuf),
    Failed(&'static str, String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Page {
    Keys,
    Settings,
}

pub enum Action {
    Choose,
    Paste,
    Page(Page),
    Back,
    Go,
    Cancel,
    NewKeys,
    MakeKeys,
    ForgetKeys,
    CopyFingerprint,
    Reveal,
    SetOutput(usize),
    OpenOutput,
    Changed,
    Minimize,
    Close,
    Drag,
}

pub struct App {
    pub screen: Screen,
    pub page: Option<Page>,
    pub keys: Keys,
    pub settings: Settings,
    pub root: Root,
    pub toast: Option<(String, f64)>,
    pub hovered: Vec<PathBuf>,
    pub hover_kind: &'static str,
    worker: Option<Worker>,
    config: PathBuf,
    initial: Vec<PathBuf>,
    dialog: Option<Dialog>,
    closing: bool,
    paste_held: bool,
    frame: u64,
    #[cfg(feature = "shots")]
    shots: crate::shots::Shots,
}

enum Dialog {
    Files,
    Folder,
}

impl App {
    pub fn new(cc: &eframe::CreationContext<'_>, initial: Vec<PathBuf>) -> Self {
        theme::install(&cc.egui_ctx);
        let config = platform::config_dir();
        let settings = settings::load(&config);
        let root = settings::app_root(platform::program_dir(), platform::fallback_dir());
        let mut keys = Keys::load(&config, &settings.private_keys);
        keys.discover(&config, std::slice::from_ref(&root.path));
        Self {
            screen: Screen::Home,
            page: None,
            keys,
            settings,
            root,
            toast: None,
            hovered: Vec::new(),
            hover_kind: "",
            worker: None,
            config,
            initial,
            dialog: None,
            closing: false,
            paste_held: false,
            frame: u64::MAX,
            #[cfg(feature = "shots")]
            shots: Default::default(),
        }
    }

    pub fn busy(&self) -> bool {
        matches!(self.screen, Screen::Working(_))
    }

    pub fn progress(&self) -> (u64, u64) {
        self.worker.as_ref().map_or((0, 0), |w| w.task.progress())
    }

    pub fn say(&mut self, text: impl Into<String>) {
        self.toast = Some((text.into(), -1.0));
    }

    /// 成品实际会放到哪个文件夹（源文件旁边时没有固定位置）。
    pub fn output_dir(&self) -> Option<PathBuf> {
        match &self.settings.output {
            Output::App => Some(self.root.path.clone()),
            Output::Folder(dir) => Some(dir.clone()),
            Output::Source => None,
        }
    }

    fn save(&mut self) {
        self.settings.private_keys = if self.settings.remember_keys {
            self.keys.private.iter().map(|k| k.path.clone()).collect()
        } else {
            Vec::new()
        };
        if !settings::save(&self.config, &self.settings) {
            self.say("设置没能保存，下次打开需要重新选");
        }
    }

    /// 拖入、粘贴、选择、启动参数，四种方式都汇到这里。
    pub fn take(&mut self, ctx: &egui::Context, paths: Vec<PathBuf>) {
        if paths.is_empty() {
            return;
        }
        if self.busy() {
            self.say("正在处理，等这批完成再放新的");
            return;
        }
        let sorted = jobs::sort(paths);
        let (publics, privates) = (sorted.public.len(), sorted.private.len());
        let mut bad = false;
        for path in &sorted.public {
            bad |= self.keys.set_public(&self.config, path).is_err();
        }
        let mut added = Vec::new();
        for path in &sorted.private {
            match self.keys.add_private(path) {
                Ok(id) => added.push(id),
                Err(_) => bad = true,
            }
        }
        if publics + privates > 0 {
            self.save();
            if bad {
                self.say("密钥文件无效");
            } else if let Screen::Need(_, Need::Private { set, .. }) = &self.screen
                && privates > 0
                && !added.iter().any(|id| set.ids.contains(id))
            {
                self.say("这把私钥不是这一组的");
            } else if publics > 0 && privates > 0 {
                self.say("公钥和私钥都记住了");
            } else if publics > 0 {
                self.say("公钥已换好");
            } else if self.page == Some(Page::Keys) || !matches!(self.screen, Screen::Need(..)) {
                self.say(format!("记住了 {} 把私钥", added.len()));
            }
        }
        if let Some(notice) = sorted.notice {
            self.say(notice);
        }
        if !sorted.jobs.is_empty() {
            self.page = None;
            self.advance(
                ctx,
                Pending {
                    jobs: sorted.jobs,
                    skipped: sorted.skipped,
                    confirm: sorted.from_folder,
                },
            );
        } else if sorted.from_folder && sorted.skipped > 0 {
            self.say("没有需要处理的文件");
        } else if publics + privates > 0
            && let Screen::Need(pending, _) = &mut self.screen
        {
            // 补上密钥后自动接着做。
            let pending = Pending {
                jobs: std::mem::take(&mut pending.jobs),
                skipped: pending.skipped,
                confirm: pending.confirm,
            };
            self.advance(ctx, pending);
        }
    }

    fn near(&self, jobs: &[Job]) -> Vec<PathBuf> {
        let mut near = vec![self.root.path.clone()];
        near.extend(self.output_dir());
        near.extend(
            jobs.iter()
                .filter_map(|j| j.source.parent().map(Into::into)),
        );
        near.sort();
        near.dedup();
        near.truncate(50);
        near
    }

    /// 密钥齐了就开始，缺什么就停下来要什么。
    fn advance(&mut self, ctx: &egui::Context, pending: Pending) {
        if pending.jobs.iter().any(|j| j.kind == Kind::Encrypt) && self.keys.public.is_none() {
            self.screen = Screen::Need(pending, Need::Public);
            return;
        }
        let near = self.near(&pending.jobs);
        let mut private: HashMap<String, [PathBuf; 2]> = HashMap::new();
        let before = self.keys.private.len();
        for set in pending.jobs.iter().filter_map(|j| j.set.as_ref()) {
            if private.contains_key(&set.fingerprint) {
                continue;
            }
            let found = self.keys.find(&set.ids, &near);
            if let [a, b, ..] = found.as_slice() {
                private.insert(set.fingerprint.clone(), [a.clone(), b.clone()]);
            } else {
                let have = [0, 1, 2].map(|i| self.keys.have(&set.ids[i]));
                let set = set.clone();
                self.screen = Screen::Need(pending, Need::Private { set, have });
                return;
            }
        }
        if self.keys.private.len() != before {
            self.save();
        }
        if pending.confirm {
            self.screen = Screen::Confirm(Pending {
                confirm: false,
                ..pending
            });
            return;
        }
        self.start(ctx, pending.jobs, private);
    }

    fn start(
        &mut self,
        ctx: &egui::Context,
        jobs: Vec<Job>,
        private: HashMap<String, [PathBuf; 2]>,
    ) {
        self.screen = Screen::Working(Working {
            index: 0,
            total: jobs.len(),
            name: jobs[0].name(),
            kind: jobs[0].kind,
            generating: false,
            canceling: false,
        });
        let plan = Plan {
            jobs,
            place: match &self.settings.output {
                Output::Source => Place::Beside,
                _ => Place::Folder(self.output_dir().unwrap_or_default()),
            },
            fallback: platform::fallback_dir(),
            public: self.keys.public.as_ref().map(|(p, _)| p.clone()),
            private,
        };
        let ctx = ctx.clone();
        self.worker = Some(jobs::start(plan, move || ctx.request_repaint()));
    }

    fn make_keys(&mut self, ctx: &egui::Context) {
        self.page = None;
        self.screen = Screen::Working(Working {
            index: 0,
            total: 1,
            name: String::new(),
            kind: Kind::Encrypt,
            generating: true,
            canceling: false,
        });
        let parent = self.output_dir().unwrap_or_else(|| self.root.path.clone());
        let ctx = ctx.clone();
        self.worker = Some(jobs::generate(parent, move || ctx.request_repaint()));
    }

    fn poll(&mut self, ctx: &egui::Context) {
        let Some(worker) = &self.worker else { return };
        let msgs: Vec<Msg> = worker.rx.try_iter().collect();
        if msgs.is_empty() {
            ctx.request_repaint_after(Duration::from_millis(50));
        }
        for msg in msgs {
            match msg {
                Msg::Started { index, name, kind } => {
                    if let Screen::Working(w) = &mut self.screen {
                        (w.index, w.name, w.kind) = (index, name, kind);
                    }
                }
                Msg::Done(report) => {
                    self.worker = None;
                    if report.canceled && report.made.is_empty() && report.failed.is_empty() {
                        self.screen = Screen::Home;
                        self.say("已取消");
                    } else {
                        let opened = self.settings.open_when_done && !self.closing;
                        self.screen = Screen::Done(report);
                        if opened {
                            self.reveal();
                        }
                    }
                }
                Msg::Generated(Ok(dir)) => {
                    self.worker = None;
                    let _ = self.keys.set_public(&self.config, &dir.join("public.qpub"));
                    if let Some((_, set)) = &self.keys.public {
                        let ids = set.ids.clone();
                        self.keys.find(&ids, std::slice::from_ref(&dir));
                    }
                    self.save();
                    self.screen = Screen::Generated(dir);
                }
                Msg::Generated(Err(e)) => {
                    self.worker = None;
                    self.screen = if e == Error::Canceled {
                        Screen::Home
                    } else {
                        Screen::Failed("没能生成密钥", e.text().into())
                    };
                }
            }
        }
        if self.closing && self.worker.is_none() {
            ctx.send_viewport_cmd(ViewportCommand::Close);
        }
    }

    fn reveal(&self) {
        match &self.screen {
            Screen::Generated(dir) => platform::open_dir(dir),
            Screen::Done(report) => {
                if let Some(last) = report.made.last() {
                    platform::reveal(&last.path);
                }
            }
            _ => {}
        }
    }

    fn inputs(&mut self, ctx: &egui::Context) {
        // 一帧可能画两遍，输入只处理一次。
        let frame = ctx.cumulative_frame_nr();
        if self.frame == frame {
            return;
        }
        self.frame = frame;

        let initial = std::mem::take(&mut self.initial);
        self.take(ctx, initial);

        let (dropped, hovered, focused, pasted) = ctx.input(|i| {
            let dropped: Vec<PathBuf> = i
                .raw
                .dropped_files
                .iter()
                .map(|f| f.path().to_path_buf())
                .filter(|p| !p.as_os_str().is_empty())
                .collect();
            let hovered: Vec<PathBuf> = i
                .raw
                .hovered_files
                .iter()
                .map(|f| f.path.clone().unwrap_or_default())
                .collect();
            let pasted = i.events.iter().any(|e| matches!(e, egui::Event::Paste(_)));
            (dropped, hovered, i.focused, pasted)
        });
        if hovered != self.hovered {
            self.hover_kind = screens::hover_text(&hovered);
            self.hovered = hovered;
        }
        self.take(ctx, dropped);

        let held = focused && platform::paste_keys_down();
        if pasted || (held && !self.paste_held) {
            self.paste(ctx);
        }
        self.paste_held = held || pasted;

        if ctx.input_mut(|i| i.consume_key(Modifiers::COMMAND, Key::O)) && !self.busy() {
            self.dialog = Some(Dialog::Files);
        }
        if ctx.input_mut(|i| i.consume_key(Modifiers::NONE, Key::Escape)) {
            self.act(
                ctx,
                if self.busy() {
                    Action::Cancel
                } else {
                    Action::Back
                },
            );
        }
    }

    fn paste(&mut self, ctx: &egui::Context) {
        let paths = paste::read_clipboard();
        if paths.is_empty() {
            self.say("剪贴板里没有文件或有效的路径");
        } else {
            self.take(ctx, paths);
        }
    }

    pub fn act(&mut self, ctx: &egui::Context, action: Action) {
        match action {
            Action::Choose => self.dialog = Some(Dialog::Files),
            Action::Paste => self.paste(ctx),
            Action::Page(page) => {
                self.page = if self.page == Some(page) {
                    None
                } else {
                    Some(page)
                };
            }
            Action::Back => {
                if self.page.take().is_none() {
                    self.screen = Screen::Home;
                }
            }
            Action::Go => {
                if let Screen::Confirm(p) = std::mem::replace(&mut self.screen, Screen::Home) {
                    self.advance(ctx, p);
                }
            }
            Action::Cancel => {
                if let Some(w) = &self.worker {
                    w.cancel();
                }
                if let Screen::Working(w) = &mut self.screen {
                    w.canceling = true;
                }
            }
            Action::NewKeys => {
                if self.keys.public.is_some() {
                    self.page = None;
                    self.screen = Screen::ConfirmNewKeys;
                } else {
                    self.make_keys(ctx);
                }
            }
            Action::MakeKeys => self.make_keys(ctx),
            Action::ForgetKeys => {
                self.keys.forget_public(&self.config);
                self.keys.private.clear();
                self.save();
                self.say("记录已清除，密钥文件还在原处");
            }
            Action::CopyFingerprint => {
                if let Some((_, set)) = &self.keys.public {
                    ctx.copy_text(set.fingerprint.clone());
                    self.say("完整指纹已复制");
                }
            }
            Action::Reveal => self.reveal(),
            Action::SetOutput(i) => {
                match i {
                    0 => self.settings.output = Output::App,
                    1 => self.settings.output = Output::Source,
                    _ => {
                        self.dialog = Some(Dialog::Folder);
                        return;
                    }
                }
                self.save();
            }
            Action::OpenOutput => {
                if let Some(dir) = self.output_dir() {
                    let _ = crate::core::make_dirs(&dir);
                    platform::open_dir(&dir);
                }
            }
            Action::Changed => self.save(),
            Action::Minimize => ctx.send_viewport_cmd(ViewportCommand::Minimized(true)),
            Action::Close => ctx.send_viewport_cmd(ViewportCommand::Close),
            Action::Drag => ctx.send_viewport_cmd(ViewportCommand::StartDrag),
        }
    }

    fn dialogs(&mut self, ctx: &egui::Context, frame: &eframe::Frame) {
        match self.dialog.take() {
            Some(Dialog::Files) => {
                let picked = rfd::FileDialog::new()
                    .set_title("选择要加密或解密的文件")
                    .set_parent(frame)
                    .pick_files();
                self.take(ctx, picked.unwrap_or_default());
            }
            Some(Dialog::Folder) => {
                let picked = rfd::FileDialog::new()
                    .set_title("选择存放位置")
                    .set_parent(frame)
                    .pick_folder();
                if let Some(dir) = picked {
                    if platform::can_store(&dir) {
                        self.settings.output = Output::Folder(dir);
                        self.save();
                    } else {
                        self.say(Error::UnsafePath.text());
                    }
                }
            }
            None => return,
        }
        ctx.request_repaint();
    }
}

impl eframe::App for App {
    fn clear_color(&self, _: &egui::Visuals) -> [f32; 4] {
        [1.0; 4]
    }

    /// 最小化时也会调用，后台消息和关闭请求在这里处理。
    fn logic(&mut self, ctx: &egui::Context, _: &mut eframe::Frame) {
        self.poll(ctx);
        if ctx.input(|i| i.viewport().close_requested())
            && let Some(w) = &self.worker
        {
            // 先清理没做完的临时文件，再关窗口。
            w.cancel();
            self.closing = true;
            if let Screen::Working(w) = &mut self.screen {
                w.canceling = true;
            }
            ctx.send_viewport_cmd(ViewportCommand::CancelClose);
        }
    }

    fn ui(&mut self, ui: &mut egui::Ui, frame: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        #[cfg(feature = "shots")]
        crate::shots::step(self, &ctx);
        #[cfg(feature = "shots")]
        let live = std::env::var_os("QENC_SHOTS").is_none();
        #[cfg(not(feature = "shots"))]
        let live = true;
        if live {
            self.inputs(&ctx);
        }
        let layout = Layout::new(ui.max_rect());
        let mut actions = Vec::new();
        screens::show(ui, &layout, self, &mut actions);
        for action in actions {
            self.act(&ctx, action);
        }
        self.dialogs(&ctx, frame);
    }

    #[cfg(windows)]
    fn on_exit(&mut self) {
        self.stop_worker();
    }

    #[cfg(not(windows))]
    fn on_exit(&mut self, _: Option<&eframe::glow::Context>) {
        self.stop_worker();
    }
}

impl App {
    /// 从系统菜单直接退出时，也要把没做完的临时文件清理掉。
    fn stop_worker(&mut self) {
        if let Some(w) = self.worker.take() {
            w.cancel_and_wait();
        }
    }
}

#[cfg(feature = "shots")]
impl App {
    pub fn shots(&mut self) -> &mut crate::shots::Shots {
        &mut self.shots
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mixed_batches_say_so() {
        let ask = |encrypt: usize, decrypt: usize, skipped| {
            let job = |kind| Job {
                kind,
                source: "a".into(),
                inside: None,
                set: None,
            };
            let mut jobs = vec![job(Kind::Encrypt); encrypt];
            jobs.extend(vec![job(Kind::Decrypt); decrypt]);
            let p = Pending {
                jobs,
                skipped,
                confirm: true,
            };
            let (title, note, go) = p.question();
            format!("{title}|{note}|{go}")
        };
        assert_eq!(ask(3, 0, 0), "加密这 3 个文件？|原文件不会改动|开始加密");
        assert_eq!(
            ask(3, 0, 1),
            "加密这 3 个文件？|另有 1 个已经是 .qage，会跳过|开始加密"
        );
        assert_eq!(ask(0, 2, 0), "解密这 2 个文件？|原文件不会改动|开始解密");
        assert_eq!(
            ask(3, 2, 1),
            "处理这 5 个文件？|3 个加密，2 个解密；另有 1 个已经是 .qage，会跳过|开始"
        );
    }
}
