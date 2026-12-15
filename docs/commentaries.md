# Multiple commentaries: spec and plan

Status: proposal, not implemented. v0.12.0 supports exactly one commentary (Matthew Henry, `mhc.tsv`). This describes how to support more without bundling them: the user supplies extra commentary files and registers them; MHC stays bundled and the default.

## 1. Commentary file format (v1)

This is the format `mhc.tsv` already uses, written down as the contract any commentary file must meet.

**Encoding.** UTF-8, LF line endings, no header row, no blank lines, no comments.

**Rows.** One row per line, tab-separated:

```
book  ch1  v1  ch2  v2  title  para  [para ...]
```

| Field | Meaning |
|---|---|
| `book` | Full book name exactly as in `bible-lookup--book-names` (`1 John`, `Psalms`, `Song of Solomon`) |
| `ch1` `v1` `ch2` `v2` | The section covers `ch1:v1` through `ch2:v2`, KJV versification. Non-negative integers |
| `title` | Section title; may be empty |
| `para` ... | One field per paragraph; at least one |

**Row kinds**, by their numbers:

| Kind | Numbers | Example |
|---|---|---|
| Book introduction | `0 0 0 0` | `Genesis	0	0	0	0		*PREFACE*	THOUGH it is …` |
| Chapter introduction | `N 0 N 0` | `John	3	0	3	0		In this chapter we have, …` |
| Section | `v1 ≥ 1` | `John	3	1	3	21	Christ's Interview with Nicodemus.	We found, …` |

A section may cross chapters (`Genesis	1	31	2	3	…`); it is shown under each chapter it touches.

**Order.** Rows within a book appear in reading order: book introduction, then per chapter its introduction followed by its sections by starting verse. The loader keeps file order, so it is the display order. Book order across the file does not matter.

**Coverage.** Partial commentaries are valid: missing books, missing chapters, and verses no section covers (for example an NT-only commentary, or one that skips genealogies). Sections should not overlap; if they do, both are shown, and a verse lands on the first one that covers it.

**Inline markup.** Only in `title` and paragraphs:

| Markup | Meaning |
|---|---|
| `_text_` | italic |
| `*text*` | bold (headings inside introductions) |
| `{John 3:21\|John iii. 21}` | cross-reference: a target `bible-lookup--parse-reference` accepts, then the text to show |

Tab, `_`, `*`, `{`, `}` and `|` are reserved, and there is no escaping, so a generator must remove them from source text or map them to something else. Markup does not nest, except that a cross-reference may sit inside `_…_`.

**Validation** (what a generator should check, as `make-mhc-tsv.py` does): 66-book names only, numbers parse, `v1 = 0` exactly for introductions, no empty rows, balanced markup, every cross-reference target parses, and no overlaps (or report the ones it allows).

## 2. Registering commentaries

Replace the single-file settings with a registry:

```elisp
(defcustom bible-lookup-commentaries
  `(("MHC" :name "Matthew Henry"
           :file ,(expand-file-name "mhc.tsv" bible-lookup--directory)))
  "Commentaries available to `bible-lookup-commentary'. ...")

(defcustom bible-lookup-default-commentary "MHC"
  "Code of the commentary `bible-lookup-commentary' shows. ...")
```

- **Code.** The key: short, unique, with no spaces (`MHC`, `JFB`, `BARNES`). It names the buffer (`*JFB*`) and is what the user types or picks.
- **`:name`.** The display name, used in the header line and the prompt. Defaults to the code.
- **`:file`.** The path to a v1 file.
- The `:type` is an alist of string keys to a plist, editable with `customize-option`.
- Files stay pure data, with no metadata header. The registry is the one place a commentary gets its name.

The user adds one like this:

```elisp
(add-to-list 'bible-lookup-commentaries
             '("JFB" :name "Jamieson-Fausset-Brown" :file "~/bible/jfb.tsv")
             t)
;; Optional: make it what c opens.
(setq bible-lookup-default-commentary "JFB")
```

**Removed:** `bible-lookup-commentary-file`, `bible-lookup-commentary-name` and `bible-lookup-commentary-code` are folded into the registry. No obsolete aliases are needed, since 0.12.0 had no users beyond its author. If `bible-lookup-default-commentary` names a code that isn't registered, `c` signals a `user-error` that names the bad code.

## 3. Which commentary a command uses

| Where | Command | Commentary |
|---|---|---|
| Reader, search results, anywhere | `c` / `bible-lookup-commentary` | `bible-lookup-default-commentary` |
| Reader, search results, anywhere | `C` / `bible-lookup-other-commentary` | Prompted (see §4) |
| Inside a commentary buffer | `g`, `n`/`p`, `N`/`P`, `i`, `v` | That buffer's own commentary |
| Inside a commentary buffer | `C` | Prompted; opens it at the section at point |

Each commentary buffer records its code in a buffer-local `bible-lookup--commentary-code`, so its commands never consult the default.

## 4. `bible-lookup-other-commentary`

```
C in *KJV* on John 3:16
  → Commentary (default JFB): _        completing-read over names; codes also accepted
  → *JFB* opens beside *MHC* at the section on John 3:16, and is selected
```

- **Prompt.** Completes over registered commentaries other than the one in the current buffer (outside a commentary buffer, other than the default). It defaults to the one chosen most recently, kept in a history variable `bible-lookup-commentary-history`.
- **Passage.** The same rule as `c`: the verse at point or the passage shown, falling back to a reference prompt. Inside a commentary buffer, it uses the section at point, so `C` in `*MHC*` means "what does JFB say here?"
- **Only one commentary registered.** It behaves like `c`, with a message saying no others are registered.
- **Window.** If the chosen commentary's buffer is already visible, reuse its window. Otherwise pop up a new window without replacing the reader or another commentary buffer (`display-buffer-pop-up-window`, then `display-buffer-use-some-window` avoiding those). See the open questions.

`c` keeps its v0.12.0 behaviour, applied to the default commentary.

## 5. Per-commentary state

The single globals become per-code state:

| v0.12.0 | Multi-commentary |
|---|---|
| `bible-lookup--commentary-index`, `-index-file` | `bible-lookup--commentary-tables`: hash of code → `(FILE INDEX DATA-BUFFER)` |
| ` *bible-lookup-commentary-data*` | ` *bible-lookup-commentary-data JFB*`, one per loaded commentary |
| `*MHC*` from a defconst | `*CODE*` from the registry key |

- **Loading.** Each commentary loads lazily on first use, about 0.2 s and memory about equal to the file size. It reloads if its registered `:file` changes.
- **Unloading.** `bible-lookup-commentary-unload` (prompted, completing over loaded commentaries) kills a commentary's data buffer and table, so a user who tries one out can free its memory. This is optional, and can come later.

## 6. Follow behaviour with several commentaries

`bible-lookup--commentary-follow` updates every visible commentary buffer, not just one. With `*MHC*` and `*JFB*` both on screen, `n` in the reader moves both to the next chapter. This needs no option: hiding a commentary's window stops it following, as now.

## 7. Partial commentaries

v0.12.0 assumes the commentary covers every chapter, which MHC does. A user-supplied file may not, so:

- **Missing book.** `c` signals `"JFB has no commentary on Genesis"`. Follow from the reader does not signal; the buffer shows that sentence as its only line, so reader navigation never errors because of a commentary.
- **Missing chapter** (a chapter with no rows, or past the commentary's last chapter for that book): it renders `Genesis 5` followed by `No commentary on this chapter.` The chapter count for `N`/`P` comes from `kjv.tsv` (`bible-lookup--chapters`), not from the commentary's highest chapter.
- **`N`/`P` across books** skip books the commentary lacks entirely, so an NT-only commentary steps from Revelation 22 back to Jude, not into Malachi.
- **Uncovered verse.** Open at the chapter's top. v0.12.0 already does this.

## 8. Producing other commentaries

Nothing else is bundled. For a user (or a future us) building one:

- **Likely sources.** CrossWire publishes public-domain commentary modules in KJV versification, such as Jamieson-Fausset-Brown, Barnes, Clarke and Gill. Check each module's `DistributionLicense` before using it.
- **Generator.** `tools/make-mhc-tsv.py` is mostly generic zCom4/OSIS handling (index layout, block decompression, OSIS to markup, reference conversion). The MHC-specific parts are the preverse-introduction split, dropping quoted KJV text, and the mis-index repairs.
- **When a second generator is actually needed**, factor the generic part into `tools/sword_commentary.py`, keep `make-mhc-tsv.py` as a thin wrapper, and write the new one the same way. Each source's quirks stay in its own script. Don't do this speculatively.

## 9. Implementation plan

Each step leaves a working package and gets its own commit, matching the repo's usual granularity.

1. **Per-commentary state, no visible change.** Add the registry (with MHC only) and `bible-lookup-default-commentary`, plus a buffer-local code and per-code tables and data buffers. Remove the three old variables. MHC must behave exactly as in 0.12.0.
2. **Partial-commentary robustness (§7).** Test with a fixture file that has 2–3 books with gaps.
3. **`bible-lookup-other-commentary` and `C`** in the reader, search and commentary modes, plus menu entries ("Other Commentary...").
4. **Follow for all visible commentary buffers (§6).**
5. **Docs.** README: a "More commentaries" section with the `add-to-list` example, and the format section retitled as the general format with `mhc.tsv` as the instance. CLAUDE.md: the architecture notes. Also a TODO.md Done entry and a version bump.

**Testing.** There's no suite. Steps 1–4 are checked with a batch script in the style used for v0.12.0, plus a small fixture TSV (a "TEST" commentary: Genesis 1 with an intro and two sections, John 3 with one section, nothing else). It exercises the default switch, `C`, both buffers following, missing books and chapters, and stepping across absent books. Every chapter of MHC must still render without leftover markup.

## 10. Open questions

- **Window for a second commentary** when the frame already has a reader and `*MHC*`: split again (three windows), or replace `*MHC*`? Recommend splitting, since side-by-side comparison is the point. A user who wants fewer windows can close one with `q`.
- **`C-u c` as a shortcut for "prompt for commentary".** Today `C-u c` forces a reference prompt. Recommend leaving it and using `C`.
- **Should `bible-lookup-default-commentary` follow the last commentary chosen with `C`?** Recommend no: the default stays what the user set, and `C`'s prompt default carries the last choice.
