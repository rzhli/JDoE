//! The two interface languages supported by the desktop.

use serde::{Deserialize, Serialize};
#[cfg(not(test))]
use std::sync::atomic::{AtomicU8, Ordering};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[repr(u8)]
pub enum Locale {
    #[default]
    #[serde(alias = "en", alias = "en-US")]
    English = 0,
    #[serde(alias = "zh", alias = "zh-CN", alias = "zh_CN")]
    SimplifiedChinese = 1,
}

impl Locale {
    pub fn label(self) -> &'static str {
        match self {
            Self::English => "English",
            Self::SimplifiedChinese => "简体中文",
        }
    }
}

#[cfg(not(test))]
static LOCALE: AtomicU8 = AtomicU8::new(Locale::English as u8);
// Independent egui contexts in parallel tests must not change one another's
// language. Production has one UI thread and a shared locale across viewports.
#[cfg(test)]
thread_local! { static TEST_LOCALE: std::cell::Cell<Locale> = const { std::cell::Cell::new(Locale::English) }; }

pub fn set_locale(locale: Locale) {
    #[cfg(not(test))]
    LOCALE.store(locale as u8, Ordering::Relaxed);
    #[cfg(test)]
    TEST_LOCALE.set(locale);
}

pub fn current_locale() -> Locale {
    #[cfg(test)]
    {
        TEST_LOCALE.get()
    }
    #[cfg(not(test))]
    match LOCALE.load(Ordering::Relaxed) {
        1 => Locale::SimplifiedChinese,
        _ => Locale::English,
    }
}

pub fn tr<'a>(locale: Locale, english: &'a str, chinese: &'a str) -> &'a str {
    match locale {
        Locale::English => english,
        Locale::SimplifiedChinese => chinese,
    }
}

pub fn t<'a>(english: &'a str, chinese: &'a str) -> &'a str {
    tr(current_locale(), english, chinese)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn locale_defaults_and_persisted_names_are_stable() {
        assert_eq!(Locale::default(), Locale::English);
        assert_eq!(
            serde_json::to_string(&Locale::SimplifiedChinese).unwrap(),
            "\"simplified_chinese\""
        );
        assert_eq!(
            serde_json::from_str::<Locale>("\"zh-CN\"").unwrap(),
            Locale::SimplifiedChinese
        );
        assert_eq!(tr(Locale::English, "Open", "打开"), "Open");
        assert_eq!(tr(Locale::SimplifiedChinese, "Open", "打开"), "打开");
    }
}
