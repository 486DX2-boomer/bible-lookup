# TODO

Feature ideas, roughly ordered by value-to-effort. No ELPA/MELPA submission planned.

## Longer-term proposals (in priority order)

1. Concordance / lexicon search: a command targeting a provider that offers
   original-language tooling — e.g. Blue Letter Bible's Hebrew/Greek search
   from an English definition. Drops in alongside the existing commands
   without changing anything we already have.
2. Backend system: abstract the provider so lookups can target sites other
   than BibleGateway (e.g. Blue Letter Bible). Extensive change — rewrites
   much of the URL building and version handling — so on hold for now, but
   kept in mind as the eventual direction.

3. Multiple commentaries: user-registered commentary files alongside the
   bundled MHC, a `bible-lookup-default-commentary` setting, and
   `bible-lookup-other-commentary` (`C`) to open another one. Nothing else
   bundled. Spec and plan: `docs/commentaries.md`.

## Rejected

- Fetch into a buffer via an API: would mean API calls and caching. Superseded
  by the bundled local KJV (v0.10.0), which needs neither.
- Org-mode link type: Danny doesn't use Org.

## Done

- v0.13.0: `W` in the reader and search results copies just the verse
  reference (`John 3:16`); `w` still copies the text with its reference and
  now reports "Copied verse".

- v0.12.0: Matthew Henry's Complete Commentary, bundled as `mhc.tsv`
  (generated from CrossWire's public-domain SWORD module by
  `tools/make-mhc-tsv.py`; Henry's quoted KJV text dropped since the reader
  shows it). `c` in the reader or search results, or
  `bible-lookup-commentary`, opens `*MHC*` on the chapter at the verse's
  section and selects it. A visible `*MHC*` follows the reader;
  cross-references are buttons. Works with either backend.

- v0.11.0: reader polish. Menu bar menus in `*KJV*` and `*KJV search*`;
  `bible-lookup-new-reader` (`M-n`) opens a second reader for side-by-side
  reading, with lookups going to the current or most recently used reader; `q`
  kills the buffer instead of burying it; a bare book name (`Hebrews`) opens
  chapter 1.

- v0.10.0: offline backend. `bible-lookup-backend` (`web` default, `local`)
  routes `bible-lookup`, `-at-point`, `-again` and `-search` to a bundled KJV
  (`kjv.tsv`, generated from eBible.org's public-domain text by
  `tools/make-kjv-tsv.py`). Read-only `*KJV*` reader in a split window and
  occur-style `*KJV search*`. An explicit non-KJV `C-u` version falls back to
  the web.

- v0.7.0: `bible-lookup-search-at-point` keyword-searches the word under the
  cursor (`thing-at-point`, built-in thingatpt.el — no external dependency).
- v0.6.0: `bible-lookup-search` keyword search via BibleGateway quicksearch
  (`?quicksearch=<query>&version=<code>`, parameters verified against the live
  site). Named with the `bible-lookup-` prefix per package-lint, not
  `bible-search` as originally sketched.
- v0.5.0: `bible-lookup-parallel` opens a reference in two translations side by
  side (`&version=A;B`); `bible-lookup--build-url` takes an optional versions
  list.
- v0.4.0: `bible-lookup-again` reopens the last lookup (prefix arg = different
  translation); `bible-lookup-at-point` now records what it opens in
  `bible-lookup-history`.
- v0.3.0: version picker on prefix argument (`C-u` prompts for the translation
  for one lookup via non-strict completion over `bible-lookup-version-codes`,
  a defcustom; works in both commands).
- v0.2.0: `bible-lookup-at-point` (regex over the current line, match whose
  bounds contain point, book names + abbreviations via `regexp-opt`), book-name
  completion in the `bible-lookup` prompt, and at-point reference as the
  prompt's default.
