# ADR 0011: Localization (English, Brazilian Portuguese) without Xcode catalogs

- **Status:** Accepted
- **Date:** 2026-12-11

## Context

Tagpane started with pt-BR texts only, but the project is public and most users read English. The usual Apple tooling for this, `.xcstrings`/`.strings` catalogs, is compiled by Xcode; Tagpane builds with SwiftPM and the Command Line Tools only (ADR 0010), so there is no catalog compiler and no `NSLocalizedString` table lookup from `Bundle.main` in a bare executable package. The receiver (ES5 JavaScript served as-is, ADR 0003) lives in the iPad's browser and has its own language, which is not the Mac's.

## Decision

- Two languages: English (`en`, the base and the fallback) and Brazilian Portuguese (`pt-BR`). Any `pt*` locale (`pt`, `pt-PT`, `pt-BR`) resolves to pt-BR; everything else, including an empty list, to English. There is no language option in Settings.
- Each side follows its own system: the Mac app reads `Locale.preferredLanguages` once at launch (`AppLanguage.resolve(preferred:)`, a pure function); the receiver follows the iPad's `navigator.language` with its own dictionary.
- The Mac app keeps every user-visible text in one typed catalog, `Sources/MonitorCore/L10n.swift`: an `L10nKey` enum and a table with the English and pt-BR text side by side, `{0}`-style placeholders and singular/plural keys where the count changes the text. Presentation types take a `Strings` value (default `Strings.current`), so tests inject a language.
- Parity tests fail when a key lacks either language, a text is empty, placeholders differ between languages, or an English text contains Portuguese accents.
- Protocol codes, log events and log fields are not translated; only the text shown to the user is. Texts sent to the receiver are the receiver's concern.
- `Info.plist` declares `CFBundleDevelopmentRegion = en` and `CFBundleLocalizations = [en, pt-BR]`, so system dialogs (permissions, open/save panels) follow the same two languages.

## Consequences

- No Xcode is needed; a missing translation is a failing test, not a silent fallback.
- Adding a language means one more column in the table, a case in `AppLanguage` and the Info.plist list.
- No translator tooling (no `.xcstrings` editor, no export to XLIFF); the table is edited as code.
- Plurals are handled by explicit keys (one/many), enough for two languages but not for languages with more plural forms.
- Dates in English use `yyyy-MM-dd` (unambiguous) and in pt-BR `dd/MM/yyyy`, not the system's date style.
- Strings read at launch: changing the system language needs an app restart.
