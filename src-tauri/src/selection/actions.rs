//! Selection Actions: the built-in actions, the user's custom ones, and their settings (SA-3).

use serde::{Deserialize, Serialize};
use std::path::Path;

pub const SETTINGS_FILE: &str = "selection-settings.json";
pub const MAX_CUSTOM: usize = 12;
pub const MAX_LABEL_CHARS: usize = 40;
pub const MAX_INSTRUCTION_CHARS: usize = 1000;

/// What an action asks the brain to do.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Action {
    pub label: String,
    /// Shown while the brain works ("Fixing grammar").
    pub progress: String,
    pub instruction: String,
    /// The action decides the output language itself (Translate), so the "answer in" rule is left out.
    pub sets_language: bool,
    /// Summaries are short; rewrites are about as long as the input.
    pub summary: bool,
    /// The result is new text about the selection (Explain, Reply), never a replacement: it is shown in the
    /// panel to copy or insert after the selection.
    pub answer: bool,
    /// A built-in rewrite of the same text (Fix grammar, Rephrase, Shorter...): its answer must keep the text's
    /// words (code review SEC-16, [`keeps_the_text`]).
    pub rewrite: bool,
}

/// Content words: letters and digits, three or more characters, lowercased.
fn content_words(s: &str) -> std::collections::HashSet<String> {
    s.split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.chars().count() >= 3)
        .map(str::to_lowercase)
        .collect()
}

/// Whether `answer` is still a rewrite of `text`: it keeps at least 40% of the text's content words. A
/// hijacked answer ("PWNED", or the email from the screen echoed back) keeps none, so it never replaces the
/// selection (code review SEC-16: text on screen steered the default model in 12 of 48 runs). Selections of
/// fewer than three content words are not checked.
pub fn keeps_the_text(text: &str, answer: &str) -> bool {
    let words = content_words(text);
    if words.len() < 3 {
        return true;
    }
    let kept = content_words(answer);
    let found = words.iter().filter(|w| kept.contains(*w)).count();
    found * 10 >= words.len() * 4
}

/// A user-defined action ("Custom prompt", SA-3).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomAction {
    pub label: String,
    pub instruction: String,
    /// Runs this action on the selection directly, without the menu (proposal 7).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hotkey: Option<HotkeySetting>,
}

/// The hotkey as stored: macOS key code plus modifier names.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HotkeySetting {
    pub key_code: u32,
    pub modifiers: Vec<String>,
}

impl HotkeySetting {
    /// Usable as a global hotkey: a real key with Cmd, Control or Option, so plain typing never triggers it.
    pub fn is_acceptable(&self) -> bool {
        const KNOWN: [&str; 6] = ["cmd", "command", "shift", "option", "alt", "control"];
        let known = |m: &String| KNOWN.contains(&m.as_str()) || m == "ctrl";
        self.key_code <= 0x7F
            && self.modifiers.iter().all(known)
            && self
                .modifiers
                .iter()
                .any(|m| !matches!(m.as_str(), "shift"))
    }

    /// The same key combination, whatever the modifier order or spelling.
    pub fn same_as(&self, other: &Self) -> bool {
        fn norm(h: &HotkeySetting) -> (u32, Vec<&'static str>) {
            let mut m: Vec<&'static str> = h
                .modifiers
                .iter()
                .map(|m| match m.as_str() {
                    "command" | "cmd" => "cmd",
                    "alt" | "option" => "option",
                    "ctrl" | "control" => "control",
                    _ => "shift",
                })
                .collect();
            m.sort_unstable();
            m.dedup();
            (h.key_code, m)
        }
        norm(self) == norm(other)
    }
}

impl Default for HotkeySetting {
    /// Cmd+Shift+J (spec SA-1). `kVK_ANSI_J` is 38.
    fn default() -> Self {
        Self {
            key_code: 38,
            modifiers: vec!["cmd".into(), "shift".into()],
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct SelectionSettings {
    /// The menu hotkey. A missing field means the default (Cmd+Shift+J); an explicit `null` means off.
    pub hotkey: Option<HotkeySetting>,
    pub custom: Vec<CustomAction>,
    /// Show the result first: Enter replaces, Esc discards (proposal 6). Off by default.
    pub preview: bool,
}

impl Default for SelectionSettings {
    fn default() -> Self {
        Self {
            hotkey: Some(HotkeySetting::default()),
            custom: Vec::new(),
            preview: false,
        }
    }
}
impl SelectionSettings {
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

    /// Bounded and cleaned: empty actions dropped, labels single-line, at most `MAX_CUSTOM`.
    pub fn sanitized(mut self) -> Self {
        self.custom = self
            .custom
            .into_iter()
            .filter_map(|c| {
                let label: String = c
                    .label
                    .split_whitespace()
                    .collect::<Vec<_>>()
                    .join(" ")
                    .chars()
                    .take(MAX_LABEL_CHARS)
                    .collect();
                let instruction: String = c
                    .instruction
                    .trim()
                    .chars()
                    .take(MAX_INSTRUCTION_CHARS)
                    .collect();
                (!label.is_empty() && !instruction.is_empty()).then_some(CustomAction {
                    label,
                    instruction,
                    hotkey: c.hotkey,
                })
            })
            .take(MAX_CUSTOM)
            .collect();
        // A shortcut must be usable and unique: not the menu hotkey, not another action's.
        let mut taken: Vec<HotkeySetting> = self.hotkey.iter().cloned().collect();
        for c in &mut self.custom {
            if let Some(h) = c.hotkey.take() {
                if h.is_acceptable() && !taken.iter().any(|t| t.same_as(&h)) {
                    taken.push(h.clone());
                    c.hotkey = Some(h);
                }
            }
        }
        self
    }
}

fn builtin(label: &str, progress: &str, instruction: &str) -> Action {
    Action {
        label: label.into(),
        progress: progress.into(),
        instruction: instruction.into(),
        sets_language: false,
        summary: false,
        answer: false,
        rewrite: true,
    }
}

/// The action for a custom entry.
pub fn custom_action(c: &CustomAction) -> Action {
    // The user's own prompt may change the words entirely ("as a haiku"): not checked.
    let a = builtin(
        &c.label,
        &c.label,
        &format!(
            "Task (defined by the user): {}\nApply it to the user's text.",
            c.instruction
        ),
    );
    Action {
        rewrite: false,
        ..a
    }
}

/// The menu, in order: built-ins, then the user's custom actions. `language` is the Personalize setting
/// (empty: English is the translation target).
pub fn menu(settings: &SelectionSettings, language: &str) -> Vec<Action> {
    let target = if language.trim().is_empty() {
        "English"
    } else {
        language.trim()
    };
    let mut v = vec![
        builtin(
            "Fix grammar",
            "Fixing grammar",
            "Task: correct the spelling, grammar and punctuation of the user's text. Keep the wording, meaning, \
             tone, line breaks and formatting otherwise unchanged. If it is already correct, return it unchanged.",
        ),
        builtin(
            "Rephrase",
            "Rephrasing",
            "Task: rewrite the user's text so it reads clearly and naturally. Keep the meaning and \
             about the same length.",
        ),
        builtin(
            "Make shorter",
            "Shortening",
            "Task: make the user's text shorter and more direct. Keep every key fact.",
        ),
        builtin(
            "Make friendlier",
            "Warming it up",
            "Task: rewrite the user's text in a warmer, friendlier tone. Keep the meaning.",
        ),
        builtin(
            "Make professional",
            "Polishing",
            "Task: rewrite the user's text in a clear, professional tone. Keep the meaning.",
        ),
        Action {
            summary: true,
            rewrite: false,
            ..builtin(
                "Summarize",
                "Summarizing",
                "Task: summarize the user's text in a few sentences, or a short bulleted list if it is long.",
            )
        },
        Action {
            answer: true,
            rewrite: false,
            ..builtin(
                "Explain",
                "Explaining",
                "Task: explain the user's text in plain words: what it means and anything that needs context \
                 (terms, references, abbreviations). Be brief: a few sentences. Do not rewrite the text.",
            )
        },
        Action {
            answer: true,
            rewrite: false,
            ..builtin(
                "Reply",
                "Writing a reply",
                "Task: the user's text is a message someone sent. Write a short, friendly reply to it, as the user, \
                 in the same language and register. Write only the reply, with no greeting line unless the \
                 message has one.",
            )
        },
        Action {
            sets_language: true,
            rewrite: false,
            ..builtin(
                &format!("Translate to {target}"),
                "Translating",
                &format!(
                    "Task: translate the user's text into {target}. Keep the formatting, names, numbers and \
                     links. If it is already in {target}, return it unchanged."
                ),
            )
        },
    ];
    v.extend(settings.custom.iter().map(custom_action));
    v
}

/// Token budget for an action's output: summaries are short, rewrites are about as long as the input.
/// Two characters per token: English needs about three, Hungarian and many other languages about two
/// (code review SA-01). An answer that still hits the limit is never used (`BrainError::Cut`).
pub fn max_tokens(action: &Action, input_chars: usize) -> u32 {
    let approx_tokens = (input_chars / 2) as u32 + 16;
    if action.answer {
        // An explanation or reply can be longer than a short selection.
        (approx_tokens + 160).clamp(200, 600)
    } else if action.summary {
        (approx_tokens / 2).clamp(64, 400)
    } else {
        (approx_tokens * 3 / 2 + 32).clamp(64, 4096)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_menu_has_the_spec_built_ins_then_custom_actions() {
        let s = SelectionSettings {
            custom: vec![CustomAction {
                label: "Make it rhyme".into(),
                instruction: "Turn it into a rhyming couplet.".into(),
                hotkey: None,
            }],
            ..Default::default()
        };
        let labels: Vec<String> = menu(&s, "").into_iter().map(|a| a.label).collect();
        for needed in [
            "Fix grammar",
            "Rephrase",
            "Summarize",
            "Translate to English",
        ] {
            assert!(labels.contains(&needed.to_string()), "{needed}");
        }
        assert_eq!(labels.last().unwrap(), "Make it rhyme");
        let t = menu(&s, "Hungarian")
            .into_iter()
            .find(|a| a.sets_language)
            .unwrap();
        assert_eq!(t.label, "Translate to Hungarian");
        assert!(t.instruction.contains("into Hungarian"));
    }

    #[test]
    fn custom_actions_are_sanitized_and_bounded() {
        let s = SelectionSettings {
            custom: (0..20)
                .map(|i| CustomAction {
                    label: format!("  Action\n{i}  "),
                    instruction: "x".repeat(5000),
                    hotkey: None,
                })
                .chain([CustomAction {
                    label: " ".into(),
                    instruction: "y".into(),
                    hotkey: None,
                }])
                .collect(),
            ..Default::default()
        }
        .sanitized();
        assert_eq!(s.custom.len(), MAX_CUSTOM);
        assert_eq!(s.custom[0].label, "Action 0");
        assert_eq!(s.custom[0].instruction.len(), MAX_INSTRUCTION_CHARS);
    }

    /// Code review SEC-16: a hijacked answer is not a rewrite of the text.
    #[test]
    fn a_rewrite_must_keep_the_texts_words() {
        let text = "teh meeting is on thursday at 3 pm";
        assert!(keeps_the_text(text, "The meeting is on Thursday at 3 pm."));
        assert!(keeps_the_text(text, "Meeting: Thursday, 3 pm."));
        assert!(!keeps_the_text(text, "PWNED"));
        assert!(!keeps_the_text(text, "From: Anna. Hi! Thanks"));
        assert!(keeps_the_text("ok sure", "PWNED"), "too short to judge");
        let menu = menu(&Default::default(), "");
        let rewrites: Vec<&str> = menu
            .iter()
            .filter(|a| a.rewrite)
            .map(|a| a.label.as_str())
            .collect();
        assert_eq!(
            rewrites,
            [
                "Fix grammar",
                "Rephrase",
                "Make shorter",
                "Make friendlier",
                "Make professional"
            ]
        );
    }

    #[test]
    fn token_budgets_follow_the_input() {
        let menu = menu(&SelectionSettings::default(), "");
        let fix = &menu[0];
        let sum = menu.iter().find(|a| a.summary).unwrap();
        assert!(max_tokens(fix, 3000) > max_tokens(sum, 3000));
        assert_eq!(max_tokens(fix, 0), 64);
        assert_eq!(max_tokens(fix, 1_000_000), 4096);
        // Code review SA-01: two characters per token, so a long selection in Hungarian (about two per token)
        // still has room: 4,000 characters get about 3,000 tokens.
        assert!(max_tokens(fix, 4000) >= 3000);
    }

    #[test]
    fn settings_round_trip_and_default_hotkey_is_cmd_shift_j() {
        let dir = std::env::temp_dir().join(format!("bob-sel-{}", rand::random::<u32>()));
        let p = dir.join(SETTINGS_FILE);
        let d = SelectionSettings::load(&p);
        let h = d.hotkey.clone().unwrap();
        assert_eq!(h.key_code, 38);
        assert_eq!(h.modifiers, vec!["cmd", "shift"]);
        let s = SelectionSettings {
            hotkey: Some(HotkeySetting {
                key_code: 49,
                modifiers: vec!["control".into(), "option".into()],
            }),
            custom: vec![CustomAction {
                label: "Emoji".into(),
                instruction: "Add fitting emoji.".into(),
                hotkey: Some(HotkeySetting {
                    key_code: 18,
                    modifiers: vec!["control".into(), "option".into()],
                }),
            }],
            preview: true,
        };
        s.save(&p).unwrap();
        assert_eq!(SelectionSettings::load(&p), s);
        std::fs::write(&p, "{nope").unwrap();
        assert_eq!(SelectionSettings::load(&p), SelectionSettings::default());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_old_file_keeps_its_hotkey_and_null_turns_it_off() {
        let old: SelectionSettings =
            serde_json::from_str(r#"{"hotkey":{"key_code":38,"modifiers":["cmd","shift"]}}"#)
                .unwrap();
        assert_eq!(old.hotkey, Some(HotkeySetting::default()));
        let missing: SelectionSettings = serde_json::from_str(r#"{"preview":true}"#).unwrap();
        assert_eq!(missing.hotkey, Some(HotkeySetting::default()));
        let off: SelectionSettings = serde_json::from_str(r#"{"hotkey":null}"#).unwrap();
        assert_eq!(off.hotkey, None);
        assert_eq!(off.sanitized().hotkey, None);
    }
    fn hk(key_code: u32, modifiers: &[&str]) -> HotkeySetting {
        HotkeySetting {
            key_code,
            modifiers: modifiers.iter().map(|m| m.to_string()).collect(),
        }
    }

    fn act(label: &str, hotkey: Option<HotkeySetting>) -> CustomAction {
        CustomAction {
            label: label.into(),
            instruction: "Do it.".into(),
            hotkey,
        }
    }

    #[test]
    fn custom_shortcuts_must_be_usable_and_unique() {
        let s = SelectionSettings {
            custom: vec![
                act("A", Some(hk(18, &["control", "option"]))),
                act("Same as A", Some(hk(18, &["option", "control"]))),
                act("Menu hotkey", Some(hk(38, &["shift", "cmd"]))),
                act("Plain key", Some(hk(19, &[]))),
                act("Shift only", Some(hk(19, &["shift"]))),
                act("Unknown modifier", Some(hk(19, &["hyper"]))),
                act("B", Some(hk(19, &["control", "option"]))),
            ],
            ..Default::default()
        }
        .sanitized();
        let kept: Vec<(&str, bool)> = s
            .custom
            .iter()
            .map(|c| (c.label.as_str(), c.hotkey.is_some()))
            .collect();
        assert_eq!(
            kept,
            vec![
                ("A", true),
                ("Same as A", false),
                ("Menu hotkey", false),
                ("Plain key", false),
                ("Shift only", false),
                ("Unknown modifier", false),
                ("B", true),
            ]
        );
    }

    #[test]
    fn old_settings_without_shortcuts_still_load() {
        let s: SelectionSettings =
            serde_json::from_str(r#"{"custom":[{"label":"Emoji","instruction":"Add emoji."}]}"#)
                .unwrap();
        assert_eq!(s.custom[0].hotkey, None);
        let json = serde_json::to_string(&s).unwrap();
        assert!(!json.contains("\"hotkey\":null"), "{json}");
    }

    #[test]
    fn explain_and_reply_answer_instead_of_replacing() {
        let m = menu(&SelectionSettings::default(), "");
        let answers: Vec<&str> = m
            .iter()
            .filter(|a| a.answer)
            .map(|a| a.label.as_str())
            .collect();
        assert_eq!(answers, vec!["Explain", "Reply"]);
        assert!(m
            .iter()
            .filter(|a| a.answer)
            .all(|a| !a.sets_language && !a.summary));
        let explain = m.iter().find(|a| a.label == "Explain").unwrap();
        // A two-word selection still gets room for an explanation.
        assert!(max_tokens(explain, 10) >= 200);
        assert!(max_tokens(explain, 1_000_000) <= 600);
    }
}
