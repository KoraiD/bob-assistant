//! The Wisp: an optional floating ghost on the screen (spec `floating-assistant`). This module holds its
//! settings (`wisp-settings.json`, off by default), builds the `set_wisp` message for the helper and applies the
//! actions the user takes in the Wisp's panel. Nothing here reads or sends text.
use crate::protocol::{CoreCommand, Hotkey, WispAssistant, WispPosition, WispSwitches};
use crate::selection::actions::HotkeySetting;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

pub const SETTINGS_FILE: &str = "wisp-settings.json";
/// Positions remembered, one per display.
pub const MAX_POSITIONS: usize = 8;
const MAX_DISPLAY_ID: usize = 64;
/// Screen coordinates are far smaller; this only rejects garbage.
const MAX_COORD: f64 = 100_000.0;
/// The main window panels the Wisp may open.
pub const PANELS: [&str; 9] = [
    "overview",
    "ghost",
    "selection",
    "dictation",
    "wisp",
    "brains",
    "personalize",
    "stats",
    "settings",
];

/// What the dictation key does while the Wisp is on (FA-8).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VoiceFunction {
    /// Type the transcript at the cursor.
    #[default]
    Dictate,
    /// The transcript is an instruction for the selected text.
    EditSelection,
    /// The transcript is a question for the assistant; the answer appears in the Wisp's panel.
    Ask,
}

impl VoiceFunction {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Dictate => "dictate",
            Self::EditSelection => "edit_selection",
            Self::Ask => "ask",
        }
    }
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "dictate" => Some(Self::Dictate),
            "edit_selection" => Some(Self::EditSelection),
            "ask" => Some(Self::Ask),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct WispSettings {
    /// Off by default (FA-1).
    pub enabled: bool,
    pub voice_function: VoiceFunction,
    /// Keep the Wisp out of screen sharing and recordings (FA-6).
    pub hide_for_sharing: bool,
    /// Hide the Wisp while BOB is paused (FA-6).
    pub hide_when_paused: bool,
    /// A macOS notification when a task needs an answer or is done while the panel is closed (FA-19). Off by
    /// default. The notification never carries text from the task.
    #[serde(default)]
    pub notify_tasks: bool,
    /// Opens or closes the Wisp's panel. A missing field means Control+Option+Space; `null` means off.
    pub hotkey: Option<HotkeySetting>,
    pub positions: Vec<WispPosition>,
}

/// Control+Option+Space. `kVK_Space` is 49.
pub fn default_hotkey() -> HotkeySetting {
    HotkeySetting {
        key_code: 49,
        modifiers: vec!["control".into(), "option".into()],
    }
}

impl Default for WispSettings {
    fn default() -> Self {
        Self {
            enabled: false,
            voice_function: VoiceFunction::default(),
            hide_for_sharing: false,
            hide_when_paused: false,
            notify_tasks: false,
            hotkey: Some(default_hotkey()),
            positions: Vec::new(),
        }
    }
}

impl WispSettings {
    /// Bounded and valid whatever the file or the UI sent.
    pub fn sanitized(mut self) -> Self {
        self.hotkey = self.hotkey.filter(HotkeySetting::is_acceptable);
        let mut kept: Vec<WispPosition> = Vec::new();
        for p in self.positions.drain(..) {
            let display: String = p
                .display
                .chars()
                .filter(|c| !c.is_control())
                .take(MAX_DISPLAY_ID)
                .collect();
            if display.is_empty() || !p.x.is_finite() || !p.y.is_finite() {
                continue;
            }
            let pos = WispPosition {
                display,
                x: p.x.clamp(-MAX_COORD, MAX_COORD),
                y: p.y.clamp(-MAX_COORD, MAX_COORD),
            };
            // One entry per display; the later one wins.
            kept.retain(|k| k.display != pos.display);
            kept.push(pos);
        }
        if kept.len() > MAX_POSITIONS {
            kept.drain(..kept.len() - MAX_POSITIONS);
        }
        self.positions = kept;
        self
    }

    pub fn load(path: &Path) -> Self {
        match std::fs::read_to_string(path) {
            Ok(text) => serde_json::from_str::<Self>(&text)
                .map(Self::sanitized)
                .unwrap_or_else(|_| {
                    crate::fsutil::set_aside_corrupt(path);
                    Self::default()
                }),
            Err(_) => Self::default(),
        }
    }

    pub fn save(&self, path: &Path) -> std::io::Result<()> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        let tmp = path.with_extension("json.tmp");
        crate::fsutil::write_private_file(
            &tmp,
            serde_json::to_string_pretty(self).map_err(std::io::Error::other)?,
        )?;
        std::fs::rename(tmp, path)
    }
}

/// Shared handle to the Wisp's settings.
#[derive(Clone)]
pub struct WispHandle {
    path: Option<PathBuf>,
    settings: Arc<Mutex<WispSettings>>,
}

impl WispHandle {
    /// `dir`: where `wisp-settings.json` lives; `None` keeps everything in memory (tests).
    pub fn new(dir: Option<&Path>) -> Self {
        let path = dir.map(|d| d.join(SETTINGS_FILE));
        let settings = path.as_deref().map(WispSettings::load).unwrap_or_default();
        Self {
            path,
            settings: Arc::new(Mutex::new(settings)),
        }
    }

    pub fn settings(&self) -> WispSettings {
        self.settings
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }

    /// Replace and save the settings (sanitized). Returns what was stored.
    pub fn set(&self, s: WispSettings) -> std::io::Result<WispSettings> {
        let s = s.sanitized();
        *self
            .settings
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = s.clone();
        self.save(&s)?;
        Ok(s)
    }

    fn update(&self, f: impl FnOnce(&mut WispSettings)) -> std::io::Result<WispSettings> {
        let mut s = self.settings();
        f(&mut s);
        self.set(s)
    }

    pub fn set_voice_function(&self, v: VoiceFunction) -> std::io::Result<WispSettings> {
        self.update(|s| s.voice_function = v)
    }

    /// Remember where the user dropped the Wisp on `display`.
    pub fn move_to(&self, display: &str, x: f64, y: f64) -> std::io::Result<WispSettings> {
        self.update(|s| {
            s.positions.push(WispPosition {
                display: display.to_string(),
                x,
                y,
            })
        })
    }

    pub fn reset_positions(&self) -> std::io::Result<WispSettings> {
        self.update(|s| s.positions.clear())
    }

    /// The voice function the dictation key follows (FA-9); `None` while the Wisp is off, when dictation
    /// behaves exactly as before.
    pub fn voice_function(&self) -> Option<VoiceFunction> {
        let s = self.settings();
        s.enabled.then_some(s.voice_function)
    }

    fn save(&self, s: &WispSettings) -> std::io::Result<()> {
        match &self.path {
            Some(p) => s.save(p),
            None => Ok(()),
        }
    }

    /// The message that makes the helper show or remove the Wisp.
    pub fn command(&self, switches: WispSwitches, assistant: WispAssistant) -> CoreCommand {
        let s = self.settings();
        // "Hide while BOB is paused" (FA-6): the helper sees the Wisp as off until BOB resumes.
        let visible = s.enabled && !(s.hide_when_paused && switches.paused);
        CoreCommand::SetWisp {
            enabled: visible,
            hide_for_sharing: s.hide_for_sharing,
            voice_function: s.voice_function.as_str().to_string(),
            hotkey: s.hotkey.filter(|_| visible).map(|h| Hotkey {
                key_code: h.key_code,
                modifiers: h.modifiers,
            }),
            positions: s.positions,
            switches,
            assistant,
        }
    }
}

/// An action from the Wisp's panel, parsed and validated (never trusts the helper's strings).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    ToggleGhost,
    ToggleSelection,
    ToggleDictation,
    PauseHour,
    PauseTomorrow,
    Resume,
    OpenPanel(&'static str),
    SetVoiceFunction(VoiceFunction),
    /// The close button on the ghost or in the panel: the Wisp goes away at once.
    TurnOff,
    /// "New chat" in the panel: the assistant forgets the earlier questions.
    NewChat,
}

pub fn parse_action(kind: &str, value: Option<&str>) -> Option<Action> {
    match (kind, value) {
        ("toggle_feature", Some("ghost")) => Some(Action::ToggleGhost),
        ("toggle_feature", Some("selection")) => Some(Action::ToggleSelection),
        ("toggle_feature", Some("dictation")) => Some(Action::ToggleDictation),
        ("pause", Some("hour")) => Some(Action::PauseHour),
        ("pause", Some("tomorrow")) => Some(Action::PauseTomorrow),
        ("pause", Some("resume")) => Some(Action::Resume),
        ("open_panel", Some(p)) => PANELS
            .iter()
            .find(|n| **n == p)
            .map(|n| Action::OpenPanel(n)),
        ("voice_function", Some(v)) => VoiceFunction::parse(v).map(Action::SetVoiceFunction),
        ("turn_off", _) => Some(Action::TurnOff),
        ("new_chat", _) => Some(Action::NewChat),
        _ => None,
    }
}

/// What the assistant may change in BOB, over the running app (after the user said yes in the panel).
pub struct AppHost(pub tauri::AppHandle);

impl crate::assistant::Host for AppHost {
    fn open_panel(&self, panel: &str) {
        crate::shell::open_panel(&self.0, panel);
    }

    fn set_feature(&self, feature: &str, on: bool) -> Result<(), String> {
        use tauri::Manager;
        let app = &self.0;
        match feature {
            "ghost" => {
                let g = app
                    .try_state::<crate::ghost::engine::GhostHandle>()
                    .ok_or("Ghost Text is not available")?;
                crate::audit::record(
                    "settings.ghost",
                    serde_json::json!({ "enabled": on, "by": "assistant" }),
                );
                g.set_enabled(on);
            }
            "selection" => {
                let sel = app
                    .try_state::<crate::selection::engine::SelectionHandle>()
                    .ok_or("Selection Actions is not available")?;
                let mut s = sel.settings();
                s.hotkey = on.then(|| s.hotkey.clone().unwrap_or_default());
                crate::audit::settings("settings.selection", &sel.settings(), &s);
                sel.set_settings(s).map_err(|e| e.to_string())?;
                if let Some(bridge) = app.try_state::<crate::native_ipc::Bridge>() {
                    let _ = bridge.send(&sel.hotkey_command());
                }
            }
            "dictation" => {
                let d = app
                    .try_state::<crate::dictation::engine::DictationHandle>()
                    .ok_or("Voice Dictation is not available")?;
                let mut s = d.settings();
                s.enabled = on;
                crate::audit::settings("settings.dictation", &d.settings(), &s);
                d.set_settings(s).map_err(|e| e.to_string())?;
                crate::commands::push_dictation(app);
            }
            other => return Err(format!("unknown feature {other}")),
        }
        crate::shell::changed(app);
        Ok(())
    }

    fn paused(&self) -> bool {
        use tauri::Manager;
        self.0
            .try_state::<Arc<crate::pause::Pause>>()
            .is_some_and(|p| p.is_paused())
    }

    fn notify(&self, notice: crate::assistant::Notice) {
        use tauri::Manager;
        if !self
            .0
            .try_state::<WispHandle>()
            .is_some_and(|w| w.settings().notify_tasks)
        {
            return;
        }
        // Fixed text only, by absolute path: nothing from the task reaches the script.
        let script = format!(
            "display notification \"{}\" with title \"BOB\"",
            notice.text()
        );
        if let Ok(mut child) = std::process::Command::new("/usr/bin/osascript")
            .args(["-e", &script])
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
        {
            std::thread::spawn(move || {
                let _ = child.wait();
            });
        }
    }

    fn pause(&self, how: &str) -> Result<(), String> {
        use crate::pause::PauseFor;
        match how {
            "hour" => crate::shell::set_pause(&self.0, Some(PauseFor::Hour)),
            "tomorrow" => crate::shell::set_pause(&self.0, Some(PauseFor::UntilTomorrow)),
            "resume" => crate::shell::set_pause(&self.0, None),
            other => return Err(format!("unknown value {other}")),
        };
        Ok(())
    }
}

/// What the panel's switches show right now, read from the same places as the Settings cards.
pub fn switches(app: &tauri::AppHandle) -> WispSwitches {
    use tauri::Manager;
    WispSwitches {
        ghost: app
            .try_state::<crate::ghost::engine::GhostHandle>()
            .is_some_and(|g| g.settings().enabled),
        selection: app
            .try_state::<crate::selection::engine::SelectionHandle>()
            .is_some_and(|s| s.settings().hotkey.is_some()),
        dictation: app
            .try_state::<crate::dictation::engine::DictationHandle>()
            .is_some_and(|d| d.settings().enabled),
        paused: app
            .try_state::<Arc<crate::pause::Pause>>()
            .is_some_and(|p| p.is_paused()),
    }
}

/// What the assistant would use, from the registry (nothing is started or contacted).
pub async fn assistant_info(app: &tauri::AppHandle) -> WispAssistant {
    use tauri::Manager;
    let Some(brains) = app.try_state::<crate::commands::Brains>() else {
        return WispAssistant::default();
    };
    match brains
        .role_config(crate::brain::registry::Role::Selection)
        .await
    {
        Some(b) if b.capabilities.chat => WispAssistant {
            ready: true,
            cloud: b.is_cloud() && b.kind != crate::brain::ProviderKind::Builtin,
            screen: b.assistant_reads_screen(),
            tools: b.assistant_uses_tools(),
            brain: b.name,
        },
        _ => WispAssistant::default(),
    }
}

/// Send the Wisp's configuration and switches to the helper. Cheap; called whenever a setting it shows changes.
pub fn push(app: &tauri::AppHandle) {
    use tauri::Manager;
    let Some(w) = app.try_state::<WispHandle>() else {
        return;
    };
    let (w, switches, app) = (w.inner().clone(), switches(app), app.clone());
    tauri::async_runtime::spawn(async move {
        let assistant = assistant_info(&app).await;
        if let Some(bridge) = app.try_state::<crate::native_ipc::Bridge>() {
            let _ = bridge.send(&w.command(switches, assistant));
        }
    });
}

/// Events from the Wisp in the helper: it was dragged, or the user acted in its panel.
pub fn on_native(app: &tauri::AppHandle, event: &crate::protocol::NativeEvent) {
    use crate::protocol::NativeEvent as E;
    use tauri::Manager;
    let Some(wisp) = app.try_state::<WispHandle>() else {
        return;
    };
    match event {
        E::WispMoved { display, x, y } => {
            if let Err(e) = wisp.move_to(display, *x, *y) {
                log::warn!("cannot save the Wisp position: {e}");
            }
        }
        // Questions for the assistant and the buttons under its answer.
        E::AssistantAsk { .. }
        | E::AssistantTask { .. }
        | E::AssistantAction { .. }
        | E::AssistantReadResult { .. }
        | E::AssistantConfirmed { .. } => {
            if let Some(a) = app.try_state::<crate::assistant::AssistantHandle>() {
                a.native(event.clone());
            }
        }
        // Whether the panel is open decides if a task may notify (phase 4).
        E::WispAction { kind, .. } if kind == "panel_state" => {
            if let Some(a) = app.try_state::<crate::assistant::AssistantHandle>() {
                a.native(event.clone());
            }
        }
        E::WispAction { kind, value } => match parse_action(kind, value.as_deref()) {
            Some(action) => apply(app, &wisp, action),
            None => log::warn!("ignored an unknown Wisp action"),
        },
        _ => {}
    }
}

fn apply(app: &tauri::AppHandle, wisp: &WispHandle, action: Action) {
    use crate::pause::PauseFor;
    use tauri::Manager;
    match action {
        Action::ToggleGhost => {
            if let Some(g) = app.try_state::<crate::ghost::engine::GhostHandle>() {
                let on = !g.settings().enabled;
                crate::audit::record("settings.ghost", serde_json::json!({ "enabled": on }));
                g.set_enabled(on);
            }
        }
        Action::ToggleSelection => {
            if let Some(sel) = app.try_state::<crate::selection::engine::SelectionHandle>() {
                let mut s = sel.settings();
                s.hotkey = match s.hotkey {
                    Some(_) => None,
                    None => Some(HotkeySetting::default()),
                };
                crate::audit::settings("settings.selection", &sel.settings(), &s);
                let _ = sel.set_settings(s);
                if let Some(bridge) = app.try_state::<crate::native_ipc::Bridge>() {
                    let _ = bridge.send(&sel.hotkey_command());
                }
            }
        }
        Action::ToggleDictation => {
            if let Some(d) = app.try_state::<crate::dictation::engine::DictationHandle>() {
                let mut s = d.settings();
                s.enabled = !s.enabled;
                crate::audit::settings("settings.dictation", &d.settings(), &s);
                let _ = d.set_settings(s);
                crate::commands::push_dictation(app);
            }
        }
        Action::PauseHour => {
            crate::shell::set_pause(app, Some(PauseFor::Hour));
        }
        Action::PauseTomorrow => {
            crate::shell::set_pause(app, Some(PauseFor::UntilTomorrow));
        }
        Action::Resume => {
            crate::shell::set_pause(app, None);
        }
        Action::OpenPanel(panel) => crate::shell::open_panel(app, panel),
        Action::SetVoiceFunction(v) => {
            let _ = wisp.set_voice_function(v);
        }
        Action::NewChat => {
            if let Some(a) = app.try_state::<crate::assistant::AssistantHandle>() {
                a.reset();
            }
        }
        Action::TurnOff => {
            let mut s = wisp.settings();
            crate::audit::settings(
                "settings.wisp",
                &s,
                &WispSettings {
                    enabled: false,
                    ..s.clone()
                },
            );
            s.enabled = false;
            let _ = wisp.set(s);
        }
    }
    // The tray, the Settings window and the Wisp's own switches all show the new state.
    crate::shell::changed(app);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp() -> PathBuf {
        let d = std::env::temp_dir().join(format!("bob-wisp-{}", rand::random::<u64>()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn off_by_default_with_control_option_space() {
        let s = WispSettings::default();
        assert!(!s.enabled);
        assert_eq!(s.voice_function, VoiceFunction::Dictate);
        assert_eq!(s.hotkey, Some(default_hotkey()));
        // A missing file and a missing field mean the defaults; an explicit null turns the shortcut off.
        let from_empty: WispSettings = serde_json::from_str("{}").unwrap();
        assert_eq!(from_empty, s);
        let off: WispSettings = serde_json::from_str(r#"{"hotkey":null}"#).unwrap();
        assert_eq!(off.hotkey, None);
    }

    #[test]
    fn settings_round_trip_through_a_private_file() {
        let dir = temp();
        let h = WispHandle::new(Some(&dir));
        h.set(WispSettings {
            enabled: true,
            voice_function: VoiceFunction::EditSelection,
            hide_for_sharing: true,
            ..Default::default()
        })
        .unwrap();
        h.move_to("d1", 10.5, 20.0).unwrap();
        let again = WispHandle::new(Some(&dir)).settings();
        assert!(again.enabled && again.hide_for_sharing);
        assert_eq!(again.voice_function, VoiceFunction::EditSelection);
        assert_eq!(
            again.positions,
            vec![WispPosition {
                display: "d1".into(),
                x: 10.5,
                y: 20.0
            }]
        );
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(dir.join(SETTINGS_FILE))
            .unwrap()
            .permissions()
            .mode();
        assert_eq!(mode & 0o777, 0o600);
    }

    #[test]
    fn a_corrupt_file_is_kept_aside_and_defaults_load() {
        let dir = temp();
        std::fs::write(dir.join(SETTINGS_FILE), "{not json").unwrap();
        let h = WispHandle::new(Some(&dir));
        assert_eq!(h.settings(), WispSettings::default());
        let aside = std::fs::read_dir(&dir)
            .unwrap()
            .filter_map(Result::ok)
            .any(|e| e.file_name().to_string_lossy().contains("corrupt"));
        assert!(aside);
    }

    #[test]
    fn positions_are_bounded_and_one_per_display() {
        let mut positions = vec![
            WispPosition {
                display: "".into(),
                x: 1.0,
                y: 1.0,
            },
            WispPosition {
                display: "bad".into(),
                x: f64::NAN,
                y: 1.0,
            },
            WispPosition {
                display: "far".into(),
                x: 9e9,
                y: -9e9,
            },
            WispPosition {
                display: "a\u{0}b".into(),
                x: 1.0,
                y: 2.0,
            },
            WispPosition {
                display: "ab".into(),
                x: 3.0,
                y: 4.0,
            },
        ];
        for i in 0..20 {
            positions.push(WispPosition {
                display: format!("d{i}"),
                x: i as f64,
                y: 0.0,
            });
        }
        let s = WispSettings {
            positions,
            ..Default::default()
        }
        .sanitized();
        assert!(s.positions.len() <= MAX_POSITIONS);
        assert!(s.positions.iter().all(|p| !p.display.is_empty()));
        assert!(s
            .positions
            .iter()
            .all(|p| p.x.abs() <= MAX_COORD && p.y.abs() <= MAX_COORD));
        let mut ids: Vec<_> = s.positions.iter().map(|p| p.display.clone()).collect();
        ids.sort();
        ids.dedup();
        assert_eq!(ids.len(), s.positions.len());
        // The later position of a display wins.
        let h = WispHandle::new(None);
        h.move_to("d", 1.0, 1.0).unwrap();
        let s = h.move_to("d", 5.0, 6.0).unwrap();
        assert_eq!(s.positions.len(), 1);
        assert_eq!((s.positions[0].x, s.positions[0].y), (5.0, 6.0));
    }

    #[test]
    fn an_unacceptable_hotkey_is_dropped() {
        let s = WispSettings {
            hotkey: Some(HotkeySetting {
                key_code: 49,
                modifiers: vec![],
            }),
            ..Default::default()
        }
        .sanitized();
        assert_eq!(s.hotkey, None);
    }

    #[test]
    fn the_helper_message_reflects_the_settings() {
        let h = WispHandle::new(None);
        let sw = WispSwitches {
            ghost: true,
            ..Default::default()
        };
        let CoreCommand::SetWisp {
            enabled, hotkey, ..
        } = h.command(sw, WispAssistant::default())
        else {
            panic!("set_wisp");
        };
        assert!(!enabled);
        assert_eq!(hotkey, None, "no shortcut while the Wisp is off");
        h.set(WispSettings {
            enabled: true,
            ..Default::default()
        })
        .unwrap();
        let CoreCommand::SetWisp {
            enabled,
            hotkey,
            voice_function,
            switches,
            ..
        } = h.command(sw, WispAssistant::default())
        else {
            panic!("set_wisp");
        };
        assert!(enabled);
        assert_eq!(hotkey.unwrap().key_code, 49);
        assert_eq!(voice_function, "dictate");
        assert!(switches.ghost);
    }

    #[test]
    fn the_wisp_can_hide_while_bob_is_paused() {
        let h = WispHandle::new(None);
        h.set(WispSettings {
            enabled: true,
            hide_when_paused: true,
            ..Default::default()
        })
        .unwrap();
        let paused = WispSwitches {
            paused: true,
            ..Default::default()
        };
        let CoreCommand::SetWisp {
            enabled, hotkey, ..
        } = h.command(paused, WispAssistant::default())
        else {
            panic!("set_wisp");
        };
        assert!(!enabled && hotkey.is_none());
        let CoreCommand::SetWisp { enabled, .. } =
            h.command(WispSwitches::default(), WispAssistant::default())
        else {
            panic!("set_wisp");
        };
        assert!(enabled, "visible again when BOB resumes");
        // Without the option, a pause leaves the Wisp where it is.
        h.set(WispSettings {
            enabled: true,
            ..Default::default()
        })
        .unwrap();
        let CoreCommand::SetWisp { enabled, .. } = h.command(paused, WispAssistant::default())
        else {
            panic!("set_wisp");
        };
        assert!(enabled);
    }

    #[test]
    fn panel_actions_are_validated() {
        assert_eq!(
            parse_action("toggle_feature", Some("ghost")),
            Some(Action::ToggleGhost)
        );
        assert_eq!(parse_action("pause", Some("resume")), Some(Action::Resume));
        assert_eq!(parse_action("turn_off", None), Some(Action::TurnOff));
        assert_eq!(parse_action("new_chat", None), Some(Action::NewChat));
        assert_eq!(
            parse_action("open_panel", Some("brains")),
            Some(Action::OpenPanel("brains"))
        );
        assert_eq!(
            parse_action("voice_function", Some("edit_selection")),
            Some(Action::SetVoiceFunction(VoiceFunction::EditSelection))
        );
        assert_eq!(
            parse_action("voice_function", Some("ask")),
            Some(Action::SetVoiceFunction(VoiceFunction::Ask))
        );
        for bad in [
            ("toggle_feature", None),
            ("toggle_feature", Some("mcp")),
            ("open_panel", Some("../etc")),
            ("voice_function", Some("teleport")),
            ("pause", Some("forever")),
            ("rm", Some("-rf")),
        ] {
            assert_eq!(parse_action(bad.0, bad.1), None, "{bad:?}");
        }
    }
}
