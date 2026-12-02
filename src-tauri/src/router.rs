//! Which parts of BOB a helper event goes to (code review VD-01). Pure, so the rules are unit-tested and the
//! simulators use the same ones as the app. Typed text, selections and transcripts only go to the engines
//! that need them, never to the UI.
use crate::protocol::NativeEvent;

/// Where one event goes.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Route {
    /// Personal context: surroundings, screen text, copied text.
    pub context: bool,
    pub dictation: bool,
    pub selection: bool,
    pub ghost: bool,
    /// The menu bar items and the UI's status (permissions only).
    pub status: bool,
    /// A (re)connected helper: send it the user's capture mode and hotkeys.
    pub configure_helper: bool,
    /// The Mac woke: warm the built-in brain up.
    pub warm_up: bool,
    /// A hotkey while BOB is paused: only say why nothing happens.
    pub paused_notice: bool,
    /// Quit BOB (the Quit Apple Event reached the helper, code review SUP-04).
    pub quit: bool,
    /// The Wisp: it was dragged, or the user acted in its panel (`wisp::on_native`). This includes the questions
    /// for the assistant and the buttons under its answers: before this flag the assistant never received them.
    pub wisp: bool,
}

/// The route for `event`. While `paused`, the Selection Actions and Dictation hotkeys reach no engine
/// (Ghost Text pauses itself).
pub fn route(event: &NativeEvent, paused: bool) -> Route {
    use NativeEvent as E;
    let hotkey = matches!(
        event,
        E::Selection { .. } | E::DictationKey { pressed: true }
    );
    if paused && hotkey {
        return Route {
            paused_notice: true,
            ..Route::default()
        };
    }
    Route {
        context: matches!(
            event,
            E::Focus { .. }
                | E::ContextState { .. }
                | E::ScreenText { .. }
                | E::ClipboardText { .. }
        ),
        // Focus and text events only tell dictation whether the field is secure and what precedes the
        // caret. `DictationSelection` makes the spoken words an instruction for the selected text.
        dictation: matches!(
            event,
            E::DictationKey { .. }
                | E::DictationSelection { .. }
                | E::Transcript { .. }
                | E::DictationError { .. }
                | E::DictationStatus { .. }
                | E::InsertRefused { .. }
                | E::Focus { .. }
                | E::TextState { .. }
                | E::Hello { .. }
        ),
        selection: matches!(
            event,
            E::Selection { .. }
                | E::MenuChoice { .. }
                | E::MenuCancel
                | E::ReplaceResult { .. }
                | E::Hello { .. }
        ),
        ghost: matches!(
            event,
            E::TextState { .. }
                | E::Focus { .. }
                | E::Key { .. }
                | E::Edit { .. }
                | E::Typo { .. }
                | E::Hello { .. }
        ),
        status: matches!(event, E::Hello { .. } | E::Permissions { .. }),
        configure_helper: matches!(event, E::Hello { .. }),
        warm_up: matches!(event, E::Woke),
        paused_notice: false,
        quit: matches!(event, E::QuitRequested),
        wisp: matches!(
            event,
            E::WispMoved { .. }
                | E::WispAction { .. }
                | E::AssistantAsk { .. }
                | E::AssistantTask { .. }
                | E::AssistantAction { .. }
                | E::AssistantReadResult { .. }
                | E::AssistantConfirmed { .. }
        ),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{EditKind, Key, MicStatus};

    fn selection() -> NativeEvent {
        NativeEvent::Selection {
            app_bundle_id: "com.apple.TextEdit".into(),
            text: "teh text".into(),
            secure: false,
            source: None,
            anchor: None,
            action: None,
        }
    }

    /// Code review VD-01: voice edit needs the selection that was there when recording started.
    #[test]
    fn the_selection_for_a_voice_edit_reaches_dictation() {
        let r = route(
            &NativeEvent::DictationSelection {
                app_bundle_id: "com.apple.mail".into(),
                text: "see you".into(),
            },
            false,
        );
        assert!(r.dictation && !r.selection && !r.ghost && !r.status);
    }

    /// While paused, the hotkeys reach no engine at all (before, Dictation got the key press first).
    /// The Wisp's questions and answer buttons must reach the Wisp code, also while BOB is paused (a question
    /// asked in the panel is not a hotkey). Regression: they were dropped and the answer never came.
    #[test]
    fn the_wisps_events_reach_the_wisp_code() {
        use crate::protocol::AssistantContext;
        for event in [
            NativeEvent::WispMoved {
                display: "d".into(),
                x: 1.0,
                y: 2.0,
            },
            NativeEvent::WispAction {
                kind: "turn_off".into(),
                value: None,
            },
            NativeEvent::AssistantAsk {
                id: 1,
                text: "q".into(),
                context: AssistantContext::default(),
            },
            NativeEvent::AssistantTask {
                id: 1,
                text: "t".into(),
                kind: "task".into(),
            },
            NativeEvent::AssistantAction {
                id: 1,
                kind: "stop".into(),
            },
            NativeEvent::AssistantReadResult {
                id: 1,
                call: 1,
                text: "t".into(),
            },
            NativeEvent::AssistantConfirmed {
                id: 1,
                call: 1,
                allow: true,
            },
        ] {
            for paused in [false, true] {
                let r = route(&event, paused);
                assert!(r.wisp, "{event:?}");
                assert!(!r.dictation && !r.selection && !r.ghost && !r.context);
            }
        }
        assert!(!route(&NativeEvent::Woke, false).wisp);
    }

    #[test]
    fn a_paused_bob_only_explains_the_hotkeys() {
        for ev in [selection(), NativeEvent::DictationKey { pressed: true }] {
            assert_eq!(
                route(&ev, true),
                Route {
                    paused_notice: true,
                    ..Route::default()
                }
            );
            let running = route(&ev, false);
            assert!(!running.paused_notice && (running.selection || running.dictation));
        }
        // Releasing the key, typing and Ghost keys still flow while paused.
        assert!(route(&NativeEvent::DictationKey { pressed: false }, true).dictation);
        assert!(
            route(
                &NativeEvent::Key {
                    key: Key::Tab,
                    shown: None
                },
                true
            )
            .ghost
        );
    }

    #[test]
    fn typed_text_and_keys_go_only_to_the_engines() {
        let text = NativeEvent::TextState {
            app_bundle_id: "x".into(),
            secure: false,
            before_caret: "private".into(),
            selection_len: 0,
            caret: None,
        };
        let r = route(&text, false);
        assert!(r.ghost && r.dictation && !r.status && !r.context && !r.selection);
        let edit = route(
            &NativeEvent::Edit {
                kind: EditKind::Type,
                text: Some("y".into()),
            },
            false,
        );
        assert_eq!(
            edit,
            Route {
                ghost: true,
                ..Route::default()
            }
        );
        let perms = route(
            &NativeEvent::Permissions {
                accessibility: true,
                microphone: MicStatus::Granted,
                screen_recording: false,
            },
            false,
        );
        assert_eq!(
            perms,
            Route {
                status: true,
                ..Route::default()
            }
        );
    }

    #[test]
    fn a_new_helper_is_configured_and_every_engine_resets() {
        let r = route(&NativeEvent::Hello { version: 5, pid: 1 }, false);
        assert!(r.configure_helper && r.dictation && r.selection && r.ghost && r.status);
        assert!(route(&NativeEvent::Woke, false).warm_up);
    }

    /// Code review SUP-04: an AppleScript quit that reached the helper quits BOB, paused or not.
    #[test]
    fn a_quit_request_quits_bob() {
        for paused in [false, true] {
            assert_eq!(
                route(&NativeEvent::QuitRequested, paused),
                Route {
                    quit: true,
                    ..Route::default()
                }
            );
        }
    }
}
