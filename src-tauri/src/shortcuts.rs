//! Every keyboard shortcut BOB has, in one place: list, validate, change and reset (protocol v6).
//!
//! The shortcuts live in three stores (Ghost Text keys in `ghost-settings.json`, the Selection menu and
//! custom action shortcuts in `selection.json`, the dictation hotkey in `dictation.json`). This module reads
//! all three into one list and decides, in plain language, whether a new key is allowed. It is pure: the
//! Tauri commands in `commands.rs` load the stores, call `set` or `reset` here, write what changed and send
//! the `Push` commands to the helper.
//!
//! Validation applies to new input only. A value already saved (an old file) still loads and runs.
use crate::dictation::settings::DictationSettings;
use crate::ghost::settings::GhostKeys;
use crate::selection::actions::{HotkeySetting, SelectionSettings};
use serde::Serialize;

/// macOS virtual key codes.
const KEY_A: u32 = 0;
const KEY_Z: u32 = 6;
const KEY_X: u32 = 7;
const KEY_C: u32 = 8;
const KEY_V: u32 = 9;
const KEY_Q: u32 = 12;
const KEY_W: u32 = 13;
const KEY_H: u32 = 4;
const KEY_M: u32 = 46;
const KEY_TAB: u32 = 48;
const KEY_SPACE: u32 = 49;
const KEY_BACKTICK: u32 = 50;
const KEY_ESCAPE: u32 = 53;
const KEY_RETURN: u32 = 36;
const KEY_DOWN: u32 = 125;
const KEY_UP: u32 = 126;

/// F1 to F20.
const FUNCTION_KEYS: [u32; 20] = [
    122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
];

/// Combinations macOS or standard editing already uses. Refused for every BOB shortcut.
const RESERVED: &[(&str, u32, &[&str])] = &[
    ("Command+Space", KEY_SPACE, &["cmd"]),
    ("Command+Tab", KEY_TAB, &["cmd"]),
    ("Command+Shift+Tab", KEY_TAB, &["cmd", "shift"]),
    ("Command+Q", KEY_Q, &["cmd"]),
    ("Command+H", KEY_H, &["cmd"]),
    ("Command+M", KEY_M, &["cmd"]),
    ("Command+W", KEY_W, &["cmd"]),
    ("Command+C", KEY_C, &["cmd"]),
    ("Command+V", KEY_V, &["cmd"]),
    ("Command+X", KEY_X, &["cmd"]),
    ("Command+A", KEY_A, &["cmd"]),
    ("Command+Z", KEY_Z, &["cmd"]),
    ("Command+`", KEY_BACKTICK, &["cmd"]),
    ("Control+Space", KEY_SPACE, &["control"]),
    ("Command+Option+Esc", KEY_ESCAPE, &["cmd", "option"]),
    ("Control+Command+Q", KEY_Q, &["control", "cmd"]),
    ("Command+Shift+3", 20, &["cmd", "shift"]),
    ("Command+Shift+4", 21, &["cmd", "shift"]),
    ("Command+Shift+5", 23, &["cmd", "shift"]),
];

/// Which shortcut. The string form is what the UI sends and receives.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShortcutId {
    GhostAcceptWord,
    GhostAcceptAll,
    GhostDismiss,
    SelectionMenu,
    DictationHold,
    /// Opens and closes the Wisp's panel.
    WispOpen,
    /// The shortcut of custom action `index`.
    Action(usize),
}

impl ShortcutId {
    pub fn as_string(&self) -> String {
        match self {
            Self::GhostAcceptWord => "ghost.accept_word".into(),
            Self::GhostAcceptAll => "ghost.accept_all".into(),
            Self::GhostDismiss => "ghost.dismiss".into(),
            Self::SelectionMenu => "selection.menu".into(),
            Self::DictationHold => "dictation.hold".into(),
            Self::WispOpen => "wisp.open".into(),
            Self::Action(i) => format!("action.{i}"),
        }
    }
    pub fn parse(s: &str) -> Result<Self, ShortcutError> {
        match s {
            "ghost.accept_word" => Ok(Self::GhostAcceptWord),
            "ghost.accept_all" => Ok(Self::GhostAcceptAll),
            "ghost.dismiss" => Ok(Self::GhostDismiss),
            "selection.menu" => Ok(Self::SelectionMenu),
            "dictation.hold" => Ok(Self::DictationHold),
            "wisp.open" => Ok(Self::WispOpen),
            other => {
                if let Some(n) = other.strip_prefix("action.") {
                    if let Ok(i) = n.parse::<usize>() {
                        return Ok(Self::Action(i));
                    }
                }
                if other.starts_with("fixed.") {
                    Err(ShortcutError::Fixed)
                } else {
                    Err(ShortcutError::Unknown)
                }
            }
        }
    }
    fn is_ghost(&self) -> bool {
        matches!(
            self,
            Self::GhostAcceptWord | Self::GhostAcceptAll | Self::GhostDismiss
        )
    }
}

/// Why a shortcut change was refused. `Display` is the sentence the user reads.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum ShortcutError {
    #[error("There is no such shortcut.")]
    Unknown,
    #[error("This shortcut is fixed and cannot be changed.")]
    Fixed,
    #[error("That is not a key BOB can use.")]
    Invalid,
    #[error(
        "Use Command, Control or Option together with another key, so ordinary typing never triggers it."
    )]
    NeedsModifier,
    #[error(
        "That key would swallow normal typing. Use Tab, Esc or a function key, or add Command, Control or Option."
    )]
    StealsTyping,
    #[error("{0} is used by macOS or by standard editing. Pick another.")]
    Reserved(String),
    #[error("Already used by \"{0}\". Change or turn off that shortcut first.")]
    Taken(String),
}

/// One row of the Shortcuts list.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ShortcutEntry {
    pub id: String,
    pub label: String,
    /// "Ghost Text", "Selection Actions" or "Voice Dictation".
    pub group: String,
    pub hotkey: Option<HotkeySetting>,
    /// What "Reset" restores. `None` when the shortcut is off by default.
    pub default: Option<HotkeySetting>,
    /// Shown but not editable.
    pub fixed: bool,
}

/// The three stores a shortcut can live in.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Stores {
    pub keys: GhostKeys,
    pub selection: SelectionSettings,
    pub dictation: DictationSettings,
    pub wisp: crate::wisp::WispSettings,
}

/// What the helper must be told after a change.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Push {
    /// `SetHotkey` (Selection menu).
    SelectionHotkey,
    /// `SetGhostKeys`.
    GhostKeys,
    /// `SetActionHotkeys`.
    ActionHotkeys,
    /// `SetDictation`.
    Dictation,
    /// `SetWisp` (the Wisp's panel shortcut).
    Wisp,
}

/// The result of `set` or `reset`: the stores to write and what to push.
#[derive(Debug, Clone, PartialEq)]
pub struct Change {
    pub stores: Stores,
    pub pushes: Vec<Push>,
}

fn hk(key_code: u32, modifiers: &[&str]) -> HotkeySetting {
    HotkeySetting {
        key_code,
        modifiers: modifiers.iter().map(|m| (*m).to_string()).collect(),
    }
}

fn default_for(id: &ShortcutId) -> Option<HotkeySetting> {
    match id {
        ShortcutId::GhostAcceptWord => Some(GhostKeys::default_accept_word()),
        ShortcutId::GhostAcceptAll => Some(GhostKeys::default_accept_all()),
        ShortcutId::GhostDismiss => Some(GhostKeys::default_dismiss()),
        ShortcutId::SelectionMenu => Some(HotkeySetting::default()),
        ShortcutId::DictationHold => DictationSettings::default().hotkey,
        ShortcutId::WispOpen => Some(crate::wisp::default_hotkey()),
        ShortcutId::Action(_) => None,
    }
}

fn fixed(id: &str, label: &str, group: &str, h: HotkeySetting) -> ShortcutEntry {
    ShortcutEntry {
        id: id.into(),
        label: label.into(),
        group: group.into(),
        hotkey: Some(h.clone()),
        default: Some(h),
        fixed: true,
    }
}

/// Every shortcut, editable ones first, then the fixed ones shown read-only.
pub fn list(s: &Stores) -> Vec<ShortcutEntry> {
    const GHOST: &str = "Ghost Text";
    const SEL: &str = "Selection Actions";
    const DICT: &str = "Voice Dictation";
    const WISP: &str = "Wisp";
    let entry =
        |id: ShortcutId, label: &str, group: &str, hotkey: Option<HotkeySetting>| ShortcutEntry {
            default: default_for(&id),
            id: id.as_string(),
            label: label.into(),
            group: group.into(),
            hotkey,
            fixed: false,
        };
    let mut out = vec![
        entry(
            ShortcutId::GhostAcceptWord,
            "Accept next word",
            GHOST,
            s.keys.accept_word.clone(),
        ),
        entry(
            ShortcutId::GhostAcceptAll,
            "Accept whole suggestion",
            GHOST,
            s.keys.accept_all.clone(),
        ),
        entry(
            ShortcutId::GhostDismiss,
            "Dismiss suggestion",
            GHOST,
            s.keys.dismiss.clone(),
        ),
        entry(
            ShortcutId::SelectionMenu,
            "Open the actions menu",
            SEL,
            s.selection.hotkey.clone(),
        ),
    ];
    for (i, c) in s.selection.custom.iter().enumerate() {
        out.push(entry(
            ShortcutId::Action(i),
            &c.label,
            SEL,
            c.hotkey.clone(),
        ));
    }
    out.push(entry(
        ShortcutId::DictationHold,
        "Hold to dictate",
        DICT,
        s.dictation.hotkey.clone(),
    ));
    out.push(entry(
        ShortcutId::WispOpen,
        "Open the Wisp panel",
        WISP,
        s.wisp.hotkey.clone(),
    ));
    out.push(fixed(
        "fixed.wisp_close",
        "Wisp panel: close",
        WISP,
        hk(KEY_ESCAPE, &[]),
    ));
    out.push(fixed(
        "fixed.menu_up",
        "Menu: previous item",
        SEL,
        hk(KEY_UP, &[]),
    ));
    out.push(fixed(
        "fixed.menu_down",
        "Menu: next item",
        SEL,
        hk(KEY_DOWN, &[]),
    ));
    out.push(fixed(
        "fixed.menu_choose",
        "Menu: choose",
        SEL,
        hk(KEY_RETURN, &[]),
    ));
    out.push(fixed(
        "fixed.menu_close",
        "Menu: close",
        SEL,
        hk(KEY_ESCAPE, &[]),
    ));
    out.push(fixed(
        "fixed.quit",
        "Quit BOB",
        "General",
        hk(KEY_Q, &["cmd"]),
    ));
    out
}

const KNOWN_MODIFIERS: [&str; 7] = [
    "cmd", "command", "shift", "option", "alt", "control", "ctrl",
];

/// Tab, Esc and F1 to F20 never type a character.
fn non_typing_key(code: u32) -> bool {
    code == KEY_TAB || code == KEY_ESCAPE || FUNCTION_KEYS.contains(&code)
}

fn has_command_control_option(h: &HotkeySetting) -> bool {
    h.modifiers.iter().any(|m| !matches!(m.as_str(), "shift"))
}

/// May `hotkey` become the shortcut `id`? `None` (turn it off) is always allowed. Checks, in order: the key is
/// a real key, the kind of key fits (global: Cmd, Control or Option; Ghost: no typing keys), it is not a
/// reserved combination, and no other editable BOB shortcut already uses it.
pub fn validate(
    id: &ShortcutId,
    hotkey: Option<&HotkeySetting>,
    all: &[ShortcutEntry],
) -> Result<(), ShortcutError> {
    let Some(h) = hotkey else {
        return Ok(());
    };
    if h.key_code > 0x7F
        || !h
            .modifiers
            .iter()
            .all(|m| KNOWN_MODIFIERS.contains(&m.as_str()))
    {
        return Err(ShortcutError::Invalid);
    }
    if id.is_ghost() {
        if !non_typing_key(h.key_code) && !has_command_control_option(h) {
            return Err(ShortcutError::StealsTyping);
        }
    } else if !h.is_acceptable() {
        return Err(ShortcutError::NeedsModifier);
    }
    for (name, code, mods) in RESERVED {
        if h.same_as(&hk(*code, mods)) {
            return Err(ShortcutError::Reserved((*name).into()));
        }
    }
    let me = id.as_string();
    if let Some(other) = all
        .iter()
        .find(|e| !e.fixed && e.id != me && e.hotkey.as_ref().is_some_and(|x| x.same_as(h)))
    {
        return Err(ShortcutError::Taken(other.label.clone()));
    }
    Ok(())
}

/// Write `hotkey` into the store that owns `id`.
fn apply(
    stores: &mut Stores,
    id: &ShortcutId,
    hotkey: Option<HotkeySetting>,
) -> Result<Vec<Push>, ShortcutError> {
    match id {
        ShortcutId::GhostAcceptWord => stores.keys.accept_word = hotkey,
        ShortcutId::GhostAcceptAll => stores.keys.accept_all = hotkey,
        ShortcutId::GhostDismiss => stores.keys.dismiss = hotkey,
        ShortcutId::SelectionMenu => stores.selection.hotkey = hotkey,
        ShortcutId::DictationHold => stores.dictation.hotkey = hotkey,
        ShortcutId::WispOpen => stores.wisp.hotkey = hotkey,
        ShortcutId::Action(i) => {
            stores
                .selection
                .custom
                .get_mut(*i)
                .ok_or(ShortcutError::Unknown)?
                .hotkey = hotkey;
        }
    }
    Ok(vec![match id {
        ShortcutId::GhostAcceptWord | ShortcutId::GhostAcceptAll | ShortcutId::GhostDismiss => {
            Push::GhostKeys
        }
        ShortcutId::SelectionMenu => Push::SelectionHotkey,
        ShortcutId::DictationHold => Push::Dictation,
        ShortcutId::WispOpen => Push::Wisp,
        ShortcutId::Action(_) => Push::ActionHotkeys,
    }])
}

/// Validate and apply a new value (`None` turns the shortcut off).
pub fn set(
    stores: &Stores,
    id: &str,
    hotkey: Option<HotkeySetting>,
) -> Result<Change, ShortcutError> {
    let id = ShortcutId::parse(id)?;
    // An action index that does not exist is unknown, whatever the key.
    if let ShortcutId::Action(i) = id {
        if i >= stores.selection.custom.len() {
            return Err(ShortcutError::Unknown);
        }
    }
    validate(&id, hotkey.as_ref(), &list(stores))?;
    let mut next = stores.clone();
    let pushes = apply(&mut next, &id, hotkey)?;
    Ok(Change {
        stores: next,
        pushes,
    })
}

/// Restore the default of one shortcut. Refused like `set` when the default is taken meanwhile.
pub fn reset(stores: &Stores, id: &str) -> Result<Change, ShortcutError> {
    let parsed = ShortcutId::parse(id)?;
    set(stores, id, default_for(&parsed))
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    fn stores() -> Stores {
        let mut s = Stores::default();
        s.selection.custom = vec![crate::selection::actions::CustomAction {
            label: "Shout".into(),
            instruction: "Capitals.".into(),
            hotkey: None,
        }];
        s
    }

    fn err(s: &Stores, id: &str, h: Option<HotkeySetting>) -> ShortcutError {
        set(s, id, h).unwrap_err()
    }

    /// Wisp FA-4: the panel shortcut is Control+Option+Space by default, can change, turn off and reset, and
    /// shares the conflict rules with every other shortcut.
    #[test]
    fn the_wisp_shortcut_follows_the_same_rules() {
        let s = stores();
        let l = list(&s);
        let row = l.iter().find(|e| e.id == "wisp.open").unwrap();
        assert_eq!(row.group, "Wisp");
        assert_eq!(row.hotkey, Some(crate::wisp::default_hotkey()));
        assert_eq!(row.default, Some(crate::wisp::default_hotkey()));
        assert!(l.iter().any(|e| e.id == "fixed.wisp_close" && e.fixed));
        // It does not clash with the dictation key (Option+Space).
        assert!(validate(&ShortcutId::WispOpen, row.hotkey.as_ref(), &l).is_ok());
        // Taking the dictation key, or a reserved combination, is refused.
        let dictation = hk(KEY_SPACE, &["option"]);
        assert!(matches!(
            err(&s, "wisp.open", Some(dictation)),
            ShortcutError::Taken(_)
        ));
        assert!(matches!(
            err(&s, "wisp.open", Some(hk(KEY_Q, &["cmd"]))),
            ShortcutError::Reserved(_)
        ));
        assert_eq!(
            err(&s, "wisp.open", Some(hk(KEY_SPACE, &[]))),
            ShortcutError::NeedsModifier
        );
        // Change, turn off, reset.
        let c = set(&s, "wisp.open", Some(hk(KEY_SPACE, &["control", "cmd"]))).unwrap();
        assert_eq!(
            c.stores.wisp.hotkey.unwrap().modifiers,
            vec!["control", "cmd"]
        );
        let off = set(&s, "wisp.open", None).unwrap();
        assert_eq!(off.stores.wisp.hotkey, None);
        let back = reset(&off.stores, "wisp.open").unwrap();
        assert_eq!(back.stores.wisp.hotkey, Some(crate::wisp::default_hotkey()));
        // Nothing else takes Control+Option+Space.
        assert!(matches!(
            err(&s, "dictation.hold", Some(crate::wisp::default_hotkey())),
            ShortcutError::Taken(_)
        ));
    }

    #[test]
    fn the_list_has_the_defaults_and_the_fixed_rows() {
        let l = list(&stores());
        let by = |id: &str| l.iter().find(|e| e.id == id).unwrap().clone();
        assert_eq!(by("ghost.accept_word").hotkey.unwrap().key_code, 48);
        assert_eq!(
            by("ghost.accept_all").hotkey.unwrap().modifiers,
            vec!["shift"]
        );
        assert_eq!(by("ghost.dismiss").hotkey.unwrap().key_code, 53);
        assert_eq!(by("selection.menu").hotkey.unwrap().key_code, 38);
        assert_eq!(by("dictation.hold").hotkey.unwrap().key_code, 49);
        assert_eq!(by("action.0").label, "Shout");
        assert!(by("action.0").hotkey.is_none() && by("action.0").default.is_none());
        assert!(by("fixed.quit").fixed && by("fixed.menu_up").fixed);
        assert!(!by("ghost.dismiss").fixed);
    }

    #[test]
    fn fixed_and_unknown_shortcuts_cannot_be_changed() {
        let s = stores();
        assert_eq!(err(&s, "fixed.quit", None), ShortcutError::Fixed);
        assert_eq!(err(&s, "nope", None), ShortcutError::Unknown);
        assert_eq!(
            err(&s, "action.5", Some(hk(18, &["cmd"]))),
            ShortcutError::Unknown
        );
    }

    #[test]
    fn reserved_combinations_are_refused_with_a_plain_message() {
        let s = stores();
        let e = err(&s, "selection.menu", Some(hk(KEY_SPACE, &["cmd"])));
        assert_eq!(e, ShortcutError::Reserved("Command+Space".into()));
        assert!(e.to_string().contains("macOS"));
        // The default Tab binding cannot be moved to Cmd+Tab either.
        assert!(matches!(
            err(&s, "ghost.accept_word", Some(hk(KEY_TAB, &["command"]))),
            ShortcutError::Reserved(_)
        ));
        for (_, code, mods) in RESERVED {
            assert!(set(&s, "selection.menu", Some(hk(*code, mods))).is_err());
        }
    }

    #[test]
    fn duplicates_are_refused_and_name_the_other_shortcut() {
        let s = stores();
        // Dictation's Option+Space is taken for the menu hotkey.
        let e = err(&s, "selection.menu", Some(hk(KEY_SPACE, &["option"])));
        assert_eq!(e, ShortcutError::Taken("Hold to dictate".into()));
        // A Ghost key against a global one, either order.
        let c = set(&s, "ghost.dismiss", Some(hk(40, &["control", "option"]))).unwrap();
        let e = set(
            &c.stores,
            "dictation.hold",
            Some(hk(40, &["option", "ctrl"])),
        )
        .unwrap_err();
        assert_eq!(e, ShortcutError::Taken("Dismiss suggestion".into()));
        // Setting a shortcut to what it already is does not conflict with itself.
        assert!(set(&s, "selection.menu", Some(HotkeySetting::default())).is_ok());
    }

    #[test]
    fn global_shortcuts_need_cmd_control_or_option() {
        let s = stores();
        assert_eq!(
            err(&s, "selection.menu", Some(hk(40, &[]))),
            ShortcutError::NeedsModifier
        );
        assert_eq!(
            err(&s, "dictation.hold", Some(hk(40, &["shift"]))),
            ShortcutError::NeedsModifier
        );
        assert_eq!(
            err(&s, "action.0", Some(hk(999, &["cmd"]))),
            ShortcutError::Invalid
        );
        assert_eq!(
            err(&s, "action.0", Some(hk(1, &["hyper"]))),
            ShortcutError::Invalid
        );
    }

    #[test]
    fn ghost_keys_cannot_steal_typing() {
        let s = stores();
        for bad in [
            hk(0, &[]),          // A
            hk(0, &["shift"]),   // Shift+A
            hk(KEY_SPACE, &[]),  // Space
            hk(KEY_RETURN, &[]), // Return
            hk(51, &[]),         // Backspace
            hk(KEY_UP, &[]),     // Up
            hk(43, &["shift"]),  // comma
        ] {
            assert_eq!(
                err(&s, "ghost.accept_word", Some(bad)),
                ShortcutError::StealsTyping
            );
        }
        // Tab, Esc, F-keys, with or without Shift, and anything with Cmd, Control or Option.
        for good in [
            hk(KEY_TAB, &["option"]),
            hk(122, &[]),
            hk(90, &["shift"]),
            hk(0, &["option"]),
            hk(11, &["control", "option"]),
        ] {
            assert!(set(&s, "ghost.accept_word", Some(good)).is_ok());
        }
    }

    #[test]
    fn turning_a_shortcut_off_is_always_allowed_and_pushes_the_owner() {
        let s = stores();
        for (id, push) in [
            ("ghost.accept_word", Push::GhostKeys),
            ("ghost.accept_all", Push::GhostKeys),
            ("ghost.dismiss", Push::GhostKeys),
            ("selection.menu", Push::SelectionHotkey),
            ("dictation.hold", Push::Dictation),
            ("wisp.open", Push::Wisp),
        ] {
            let c = set(&s, id, None).unwrap();
            assert_eq!(c.pushes, vec![push], "{id}");
            assert!(list(&c.stores)
                .iter()
                .find(|e| e.id == id)
                .unwrap()
                .hotkey
                .is_none());
        }
        let c = set(&s, "action.0", Some(hk(18, &["control", "option"]))).unwrap();
        assert_eq!(c.pushes, vec![Push::ActionHotkeys]);
        assert_eq!(
            c.stores.selection.custom[0].hotkey,
            Some(hk(18, &["control", "option"]))
        );
    }

    #[test]
    fn a_change_touches_only_its_own_store() {
        let s = stores();
        let c = set(&s, "ghost.dismiss", Some(hk(122, &[]))).unwrap();
        assert_eq!(c.stores.selection, s.selection);
        assert_eq!(c.stores.dictation, s.dictation);
        assert_eq!(c.stores.keys.accept_word, s.keys.accept_word);
        assert_eq!(c.stores.keys.dismiss, Some(hk(122, &[])));
    }

    #[test]
    fn reset_restores_the_default_unless_it_is_taken() {
        let s = stores();
        let c = set(&s, "ghost.accept_word", Some(hk(122, &[]))).unwrap();
        let back = reset(&c.stores, "ghost.accept_word").unwrap();
        assert_eq!(back.stores.keys, GhostKeys::default());
        // Another shortcut now holds Tab: the reset says so instead of creating a duplicate.
        let mut c = set(&s, "ghost.accept_word", Some(hk(122, &[]))).unwrap();
        c.stores = set(&c.stores, "ghost.dismiss", Some(hk(KEY_TAB, &[])))
            .unwrap()
            .stores;
        assert_eq!(
            reset(&c.stores, "ghost.accept_word").unwrap_err(),
            ShortcutError::Taken("Dismiss suggestion".into())
        );
        // An action's default is "off".
        let c = set(&s, "action.0", Some(hk(18, &["cmd"]))).unwrap();
        assert!(reset(&c.stores, "action.0")
            .unwrap()
            .stores
            .selection
            .custom[0]
            .hotkey
            .is_none());
    }

    #[test]
    fn saved_values_that_break_the_rules_still_list_and_do_not_block_other_changes() {
        // An old file with Cmd+Space on the menu and a bare letter on a Ghost key.
        let mut s = stores();
        s.selection.hotkey = Some(hk(KEY_SPACE, &["cmd"]));
        s.keys.accept_all = Some(hk(0, &[]));
        let l = list(&s);
        assert_eq!(
            l.iter()
                .find(|e| e.id == "ghost.accept_all")
                .unwrap()
                .hotkey,
            Some(hk(0, &[]))
        );
        assert!(set(&s, "ghost.dismiss", Some(hk(122, &[]))).is_ok());
    }

    const SETTABLE: [&str; 5] = [
        "ghost.accept_word",
        "ghost.accept_all",
        "ghost.dismiss",
        "selection.menu",
        "dictation.hold",
    ];

    proptest! {
        #[test]
        fn validate_never_panics(
            code in any::<u32>(),
            mods in proptest::collection::vec("[a-z]{0,8}", 0..5),
            which in 0usize..6,
        ) {
            let s = stores();
            let id = if which < 5 { SETTABLE[which].to_string() } else { "action.0".to_string() };
            let _ = set(&s, &id, Some(HotkeySetting { key_code: code, modifiers: mods }));
        }

        #[test]
        fn an_accepted_ghost_key_never_steals_typing(
            code in 0u32..0x80,
            mods in proptest::sample::subsequence(vec!["cmd", "shift", "option", "control"], 0..=4),
        ) {
            let s = stores();
            let h = hk(code, &mods);
            if set(&s, "ghost.accept_word", Some(h.clone())).is_ok() {
                prop_assert!(non_typing_key(code) || mods.iter().any(|m| *m != "shift"));
                prop_assert!(RESERVED.iter().all(|(_, c, m)| !h.same_as(&hk(*c, m))));
            }
        }

        #[test]
        fn conflicts_are_symmetric(
            a in 0usize..5,
            b in 0usize..5,
            code in 0u32..0x80,
            mods in proptest::sample::subsequence(vec!["cmd", "option", "control"], 1..=3),
        ) {
            prop_assume!(a != b);
            let h = hk(code, &mods);
            let s = stores();
            // First A takes the key, then B cannot; and the other way round.
            if let Ok(c) = set(&s, SETTABLE[a], Some(h.clone())) {
                prop_assert!(matches!(set(&c.stores, SETTABLE[b], Some(h.clone())), Err(ShortcutError::Taken(_))));
            }
            if let Ok(c) = set(&s, SETTABLE[b], Some(h.clone())) {
                prop_assert!(matches!(set(&c.stores, SETTABLE[a], Some(h)), Err(ShortcutError::Taken(_))));
            }
        }
    }
}
