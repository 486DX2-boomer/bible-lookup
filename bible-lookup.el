;;; bible-lookup.el --- Look up Bible passages on BibleGateway  -*- lexical-binding: t; -*-

;; Author: Danny Feller <danny@dfeller.xyz>
;; Version: 0.13.0
;; Package-Requires: ((emacs "25.1"))
;; Keywords: convenience, hypermedia
;; URL: https://github.com/486DX2-boomer/bible-lookup

;; This file is not part of GNU Emacs.

;;; Commentary:

;; `bible-lookup' prompts for a Bible reference (with book-name
;; completion, defaulting to the reference at point) and opens it on
;; biblegateway.com in your default browser.  `bible-lookup-at-point'
;; opens the reference under the cursor directly.
;;
;; The translation defaults to KJV:
;;
;;   (setq bible-lookup-version "ESV")
;;
;; To read and search the bundled KJV text (kjv.tsv) offline, in a
;; read-only buffer in a split window instead of the browser:
;;
;;   (setq bible-lookup-backend 'local)

;;; Code:

(require 'browse-url)
(require 'cl-lib)
(require 'subr-x)
(require 'thingatpt)
(require 'url-util)

(defgroup bible-lookup nil
  "Look up Bible passages on BibleGateway."
  :group 'convenience
  :prefix "bible-lookup-")

(defcustom bible-lookup-version "KJV"
  "Bible translation to use when looking up passages.
This is the version code BibleGateway expects, e.g. \"KJV\",
\"ESV\", \"NIV\", or \"NASB\"."
  :type 'string
  :group 'bible-lookup)

(defcustom bible-lookup-version-codes
  '("KJV" "NKJV" "ESV" "NIV" "NASB" "NLT" "CSB" "AMP" "MSG" "RSV")
  "Version codes offered when prompting for a translation.
Completion is not strict; any code BibleGateway recognizes may be
entered even if it is not in this list."
  :type '(repeat string)
  :group 'bible-lookup)

(defcustom bible-lookup-backend 'web
  "Where `bible-lookup' and `bible-lookup-search' show results.
`web' opens BibleGateway in the browser.  `local' shows the
bundled KJV text (see `bible-lookup-local-file') in a read-only
buffer.  With `local', a lookup still goes to BibleGateway when a
prefix argument requests a translation other than KJV.
`bible-lookup-parallel' and the lexicon commands always use the
web."
  :type '(choice (const :tag "BibleGateway in the browser" web)
                 (const :tag "Bundled KJV text in Emacs" local))
  :group 'bible-lookup)

(defconst bible-lookup--directory
  (file-name-directory (or load-file-name buffer-file-name default-directory))
  "Directory this library was loaded from.")

(defcustom bible-lookup-local-file
  (expand-file-name "kjv.tsv" bible-lookup--directory)
  "File holding the Bible text used by the `local' backend.
Each line is BOOK, CHAPTER, VERSE and TEXT separated by tabs, with
BOOK spelled as in `bible-lookup--book-names':

  John<TAB>3<TAB>16<TAB>For God so loved the world, ..."
  :type 'file
  :group 'bible-lookup)

(defconst bible-lookup-local-version "KJV"
  "Version code of the text in `bible-lookup-local-file'.")

(defcustom bible-lookup-commentary-file
  (expand-file-name "mhc.tsv" bible-lookup--directory)
  "File holding the commentary shown by `bible-lookup-commentary'.
Each line is one section: BOOK, CH1, V1, CH2, V2, TITLE and then
one field per paragraph, separated by tabs.  The section covers
CH1:V1 through CH2:V2.  V1 = V2 = 0 marks a chapter introduction,
and all four numbers 0 the book introduction.  Paragraphs may
contain _italic_, *bold* and {TARGET|TEXT} cross-references:

  John<TAB>3<TAB>1<TAB>3<TAB>21<TAB>Christ's Interview ...<TAB>We found ..."
  :type 'file
  :group 'bible-lookup)

(defconst bible-lookup-commentary-name "Matthew Henry"
  "Name of the commentary in `bible-lookup-commentary-file'.")

(defconst bible-lookup-commentary-code "MHC"
  "Short name of the commentary, used for its buffer name.")

(defface bible-lookup-chapter-heading
  '((t :inherit bold :height 1.2))
  "Face for chapter headings in the local Bible reader."
  :group 'bible-lookup)

(defface bible-lookup-verse-number
  '((t :inherit shadow))
  "Face for verse numbers in the local Bible reader."
  :group 'bible-lookup)

(defface bible-lookup-highlight
  '((t :inherit highlight))
  "Face for the requested verses in the local Bible reader."
  :group 'bible-lookup)

(defface bible-lookup-reference
  '((t :inherit font-lock-constant-face))
  "Face for references in local search results."
  :group 'bible-lookup)

(defface bible-lookup-match
  '((t :inherit match))
  "Face for matched words in local search results."
  :group 'bible-lookup)

(defface bible-lookup-commentary-heading
  '((t :inherit bold))
  "Face for section headings in the commentary buffer."
  :group 'bible-lookup)

(defconst bible-lookup-base-url "https://www.biblegateway.com/passage/"
  "Base URL for BibleGateway passage lookups.")

(defconst bible-lookup-search-url "https://www.biblegateway.com/quicksearch/"
  "Base URL for BibleGateway keyword searches.")

(defconst bible-lookup-lexicon-url "https://www.blueletterbible.org/search/search.cfm"
  "Base URL for Blue Letter Bible lexical concordance searches.")

(defconst bible-lookup--book-names
  '("Genesis" "Exodus" "Leviticus" "Numbers" "Deuteronomy"
    "Joshua" "Judges" "Ruth" "1 Samuel" "2 Samuel"
    "1 Kings" "2 Kings" "1 Chronicles" "2 Chronicles" "Ezra"
    "Nehemiah" "Esther" "Job" "Psalms" "Proverbs"
    "Ecclesiastes" "Song of Solomon" "Isaiah" "Jeremiah" "Lamentations"
    "Ezekiel" "Daniel" "Hosea" "Joel" "Amos"
    "Obadiah" "Jonah" "Micah" "Nahum" "Habakkuk"
    "Zephaniah" "Haggai" "Zechariah" "Malachi"
    "Matthew" "Mark" "Luke" "John" "Acts"
    "Romans" "1 Corinthians" "2 Corinthians" "Galatians" "Ephesians"
    "Philippians" "Colossians" "1 Thessalonians" "2 Thessalonians"
    "1 Timothy" "2 Timothy" "Titus" "Philemon" "Hebrews"
    "James" "1 Peter" "2 Peter" "1 John" "2 John" "3 John"
    "Jude" "Revelation")
  "The 66 book names, used for completion and at-point matching.")

(defconst bible-lookup--book-abbreviations
  '(("Gen" . "Genesis") ("Exod" . "Exodus") ("Ex" . "Exodus")
    ("Lev" . "Leviticus") ("Num" . "Numbers")
    ("Deut" . "Deuteronomy") ("Dt" . "Deuteronomy")
    ("Josh" . "Joshua") ("Judg" . "Judges") ("Jdg" . "Judges")
    ("Ru" . "Ruth") ("1 Sam" . "1 Samuel") ("2 Sam" . "2 Samuel")
    ("1 Kgs" . "1 Kings") ("2 Kgs" . "2 Kings")
    ("1 Chron" . "1 Chronicles") ("2 Chron" . "2 Chronicles")
    ("1 Chr" . "1 Chronicles") ("2 Chr" . "2 Chronicles")
    ("Neh" . "Nehemiah") ("Esth" . "Esther")
    ("Ps" . "Psalms") ("Psa" . "Psalms") ("Psalm" . "Psalms")
    ("Prov" . "Proverbs") ("Eccl" . "Ecclesiastes")
    ("Song" . "Song of Solomon") ("Song of Songs" . "Song of Solomon")
    ("Isa" . "Isaiah") ("Jer" . "Jeremiah") ("Lam" . "Lamentations")
    ("Ezek" . "Ezekiel") ("Dan" . "Daniel") ("Hos" . "Hosea")
    ("Obad" . "Obadiah") ("Jon" . "Jonah") ("Mic" . "Micah")
    ("Nah" . "Nahum") ("Hab" . "Habakkuk") ("Zeph" . "Zephaniah")
    ("Hag" . "Haggai") ("Zech" . "Zechariah") ("Mal" . "Malachi")
    ("Matt" . "Matthew") ("Mt" . "Matthew") ("Mk" . "Mark")
    ("Lk" . "Luke") ("Jn" . "John") ("Rom" . "Romans")
    ("1 Cor" . "1 Corinthians") ("2 Cor" . "2 Corinthians")
    ("Gal" . "Galatians") ("Eph" . "Ephesians")
    ("Phil" . "Philippians") ("Col" . "Colossians")
    ("1 Thess" . "1 Thessalonians") ("2 Thess" . "2 Thessalonians")
    ("1 Tim" . "1 Timothy") ("2 Tim" . "2 Timothy") ("Tit" . "Titus")
    ("Phlm" . "Philemon") ("Philem" . "Philemon") ("Heb" . "Hebrews")
    ("Jas" . "James") ("1 Pet" . "1 Peter") ("2 Pet" . "2 Peter")
    ("1 Jn" . "1 John") ("2 Jn" . "2 John") ("3 Jn" . "3 John")
    ("Rev" . "Revelation"))
  "Common book-name abbreviations and the books they stand for.")

(defconst bible-lookup--single-chapter-books
  '("Obadiah" "Philemon" "2 John" "3 John" "Jude")
  "Books with one chapter, where \"Jude 5\" means verse 5.")

(defconst bible-lookup--reference-re
  (concat "\\b\\(?:"
          (regexp-opt (append bible-lookup--book-names
                              (mapcar #'car bible-lookup--book-abbreviations)))
          "\\)\\.?\\s-+[0-9]+"
          "\\(?::[0-9]+\\)?"
          "\\(?:[-–][0-9]+\\(?::[0-9]+\\)?\\)?")
  "Regexp matching a Bible reference such as \"Isaiah 23:1\".
Matches a known book name or abbreviation, a chapter number, and
an optional \":verse\" and \"-range\".")

(defvar bible-lookup-history nil
  "Minibuffer history for `bible-lookup'.")

(defvar bible-lookup-version-history nil
  "Minibuffer history for translation prompts.")

(defvar bible-lookup-search-history nil
  "Minibuffer history for `bible-lookup-search'.")

(defvar bible-lookup-lexicon-history nil
  "Minibuffer history for `bible-lookup-lexicon'.")

(defun bible-lookup--read-version (&optional prompt default)
  "Prompt for a translation code with completion.
PROMPT defaults to a generic prompt; DEFAULT, which may be nil,
is offered as the default input."
  (completing-read
   (or prompt (format "Translation (default %s): " bible-lookup-version))
   bible-lookup-version-codes
   nil nil nil 'bible-lookup-version-history default))

(defun bible-lookup--use-local-p (version)
  "Return non-nil if a lookup should use the local text.
VERSION is the translation explicitly requested for this lookup,
or nil if none was."
  (and (eq bible-lookup-backend 'local)
       (or (null version)
           (string= (upcase version) bible-lookup-local-version))))

(defun bible-lookup--version-label (version)
  "Return the translation code to label a lookup in VERSION with."
  (if (bible-lookup--use-local-p version)
      bible-lookup-local-version
    (or version bible-lookup-version)))

(defun bible-lookup--build-url (reference &optional versions)
  "Return the BibleGateway URL for REFERENCE.
REFERENCE is a string such as \"Genesis 1:1\" or \"Psalm 23\".
Optional VERSIONS is a list of translation codes shown side by
side; it defaults to `bible-lookup-version' alone."
  (concat bible-lookup-base-url
          "?search=" (url-hexify-string reference)
          "&version="
          (mapconcat #'url-hexify-string
                     (or versions (list bible-lookup-version))
                     ";")))

(defun bible-lookup--reference-at-point ()
  "Return the Bible reference at point, or nil if there is none.
In the local reader and search results this is the verse at point."
  (or (get-text-property (point) 'bible-lookup-reference)
      (let ((case-fold-search t)
            (pt (point))
            (found nil))
        (save-excursion
          (beginning-of-line)
          (while (and (not found)
                      (re-search-forward bible-lookup--reference-re
                                         (line-end-position) t))
            (when (and (<= (match-beginning 0) pt)
                       (<= pt (match-end 0)))
              (setq found (match-string-no-properties 0)))))
        found)))

(defun bible-lookup--region-string ()
  "Return the active region as a trimmed string, or nil if there is none."
  (when (use-region-p)
    (let ((text (string-trim
                 (buffer-substring-no-properties
                  (region-beginning) (region-end)))))
      (unless (string-blank-p text)
        text))))

(defun bible-lookup--completion-table (string pred action)
  "Completion table for Bible references.
Completes STRING against book names until a chapter number
follows, then accepts STRING as-is.  PRED and ACTION are as for
programmed completion."
  (cond
   ((eq action 'metadata)
    '(metadata (category . bible-reference)
               (display-sort-function . identity)
               (cycle-sort-function . identity)))
   ((string-match-p "[A-Za-z]\\.?\\s-+[0-9]" string)
    (complete-with-action action (list string) string pred))
   (t
    (complete-with-action action bible-lookup--book-names string pred))))

;;;; Local backend: reference parsing

(defun bible-lookup--canonical-book (name)
  "Return the full book name for NAME, a name or abbreviation, or nil.
Matching ignores case, a trailing period, and the space after a
leading number (\"1Cor\")."
  (let* ((name (replace-regexp-in-string "\\s-+" " " (string-trim name)))
         (name (replace-regexp-in-string "\\.\\'" "" name))
         (name (replace-regexp-in-string "\\`\\([1-3]\\) ?" "\\1 " name)))
    (or (car (member-ignore-case name bible-lookup--book-names))
        (cdr (assoc-string name bible-lookup--book-abbreviations t)))))

(defun bible-lookup--parse-reference (reference)
  "Parse REFERENCE into a list (BOOK CH1 V1 CH2 V2), or return nil.
BOOK is the full book name.  The passage runs from chapter CH1,
verse V1 to chapter CH2, verse V2.  V1 and V2 are nil when whole
chapters were requested.  Accepts \"Psalm 23\", \"John 3:16\",
\"John 3:16-18\", \"Gen 1:31-2:3\" and \"Ruth 1-2\"; in single-chapter
books, \"Jude 5\" means verse 5.  A book name alone, such as
\"Hebrews\", means its first chapter."
  (let* ((case-fold-search t)
         (reference (string-trim reference))
         (whole-book (bible-lookup--canonical-book reference)))
    (if whole-book
        (list whole-book 1 nil 1 nil)
      (when (string-match
             (concat "\\`\\(.*[[:alpha:].]\\)\\s-*\\([0-9]+\\)"
                     "\\(?::\\([0-9]+\\)\\)?"
                     "\\(?:\\s-*[-–]\\s-*\\([0-9]+\\)\\(?::\\([0-9]+\\)\\)?\\)?\\'")
             reference)
        (let* ((num (lambda (n) (and (match-beginning n)
                                     (string-to-number (match-string n reference)))))
               (ch1 (funcall num 2))
               (v1 (funcall num 3))
               (end (funcall num 4))
               (v2 (funcall num 5))
               ;; Last, since it clobbers the match data.
               (book (bible-lookup--canonical-book (match-string 1 reference))))
          (when book
            (cond
             ;; "Jude 5", "Jude 3-5": the numbers are verses.
             ((and (null v1) (null v2)
                   (member book bible-lookup--single-chapter-books))
              (list book 1 ch1 1 (or end ch1)))
             ;; "John 3:16-4:2"
             (v2 (list book ch1 (or v1 1) end v2))
             ;; "John 3:16-18"
             ((and v1 end) (list book ch1 v1 ch1 end))
             ;; "John 3:16"
             (v1 (list book ch1 v1 ch1 v1))
             ;; "Psalm 23", "Ruth 1-2"
             (t (list book ch1 nil (or end ch1) nil)))))))))

(defun bible-lookup--format-reference (ref)
  "Return parsed reference REF as a string such as \"John 3:16-18\"."
  (pcase-let ((`(,book ,ch1 ,v1 ,ch2 ,v2) ref))
    (concat book " " (number-to-string ch1)
            (cond ((null v1) (if (= ch1 ch2) "" (format "-%d" ch2)))
                  ((/= ch1 ch2) (format ":%d-%d:%d" v1 ch2 v2))
                  ((= v1 v2) (format ":%d" v1))
                  (t (format ":%d-%d" v1 v2))))))

;;;; Local backend: text

(defvar bible-lookup--local-table nil
  "Hash table mapping book names to vectors of chapters.
Each chapter is a vector of verse strings.  Loaded on first use.")

(defvar bible-lookup--local-table-file nil
  "File `bible-lookup--local-table' was loaded from.")

(defun bible-lookup--read-local-file (file)
  "Read FILE in the format of `bible-lookup-local-file' into a table.
See `bible-lookup--local-table' for the table's layout."
  (unless (file-readable-p file)
    (user-error "Local Bible text not found: %s" file))
  (let ((books (make-hash-table :test #'equal)))
    ;; First collect (CHAPTER VERSE TEXT) rows per book, newest first.
    (with-temp-buffer
      (let ((coding-system-for-read 'utf-8))
        (insert-file-contents file))
      (goto-char (point-min))
      (while (not (eobp))
        (let ((fields (split-string (buffer-substring-no-properties
                                     (point) (line-end-position))
                                    "\t")))
          (when (= (length fields) 4)
            (push (list (string-to-number (nth 1 fields))
                        (string-to-number (nth 2 fields))
                        (nth 3 fields))
                  (gethash (nth 0 fields) books))))
        (forward-line 1)))
    ;; Then turn each book's rows into a vector of verse vectors.
    (maphash
     (lambda (book rows)
       (let ((chapters (make-vector (apply #'max (mapcar #'car rows)) nil)))
         (dolist (row rows)
           (push row (aref chapters (1- (car row)))))
         (dotimes (i (length chapters))
           (let* ((verses (aref chapters i))
                  (vec (make-vector (apply #'max 0 (mapcar #'cadr verses)) "")))
             (dolist (row verses)
               (aset vec (1- (nth 1 row)) (nth 2 row)))
             (aset chapters i vec)))
         (puthash book chapters books)))
     books)
    books))

(defun bible-lookup--local-text ()
  "Return the local Bible text, loading it if needed."
  (unless (and bible-lookup--local-table
               (equal bible-lookup--local-table-file bible-lookup-local-file))
    (setq bible-lookup--local-table
          (bible-lookup--read-local-file bible-lookup-local-file)
          bible-lookup--local-table-file bible-lookup-local-file))
  bible-lookup--local-table)

(defun bible-lookup--chapters (book)
  "Return the vector of chapters of BOOK in the local text."
  (or (gethash book (bible-lookup--local-text))
      (user-error "%s is not in %s" book bible-lookup-local-file)))

(defun bible-lookup--resolve (ref)
  "Check parsed reference REF against the local text.
Return REF with an over-long range end clamped to the end of the
chapter or book; signal an error if it starts past the end."
  (pcase-let* ((`(,book ,ch1 ,v1 ,ch2 ,v2) ref)
               (chapters (bible-lookup--chapters book))
               (count (length chapters)))
    (when (or (< ch1 1) (> ch1 count))
      (user-error "%s has %d chapter%s" book count (if (= count 1) "" "s")))
    (when (and v1 (or (< v1 1) (> v1 (length (aref chapters (1- ch1))))))
      (user-error "%s %d has %d verses"
                  book ch1 (length (aref chapters (1- ch1)))))
    (when (> ch2 count)
      (setq ch2 count
            v2 (and v2 (length (aref chapters (1- count))))))
    (when v2
      (setq v2 (min v2 (length (aref chapters (1- ch2))))))
    (when (or (< ch2 ch1) (and v1 (= ch1 ch2) (< v2 v1)))
      (user-error "Range ends before it starts"))
    (list book ch1 v1 ch2 v2)))

;;;; Local backend: reader buffer

(defconst bible-lookup--display-action
  '((display-buffer-reuse-window
     display-buffer-pop-up-window
     display-buffer-use-some-window))
  "How the reader and search buffers are shown: in a split window.")

(defvar-local bible-lookup--displayed nil
  "Parsed reference shown in this reader buffer.")

(defvar bible-lookup-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map "n" #'bible-lookup-next-chapter)
    (define-key map "p" #'bible-lookup-previous-chapter)
    (define-key map "g" #'bible-lookup)
    (define-key map "s" #'bible-lookup-search)
    (define-key map "w" #'bible-lookup-copy-verse)
    (define-key map "W" #'bible-lookup-copy-reference)
    (define-key map "c" #'bible-lookup-commentary)
    (define-key map "q" #'bible-lookup-quit)
    (define-key map (kbd "M-n") #'bible-lookup-new-reader)
    map)
  "Keymap for `bible-lookup-mode'.")

(easy-menu-define bible-lookup-mode-menu bible-lookup-mode-map
  "Menu for `bible-lookup-mode'."
  '("Bible"
    ["Look Up Reference..." bible-lookup]
    ["Open in New Reader..." bible-lookup-new-reader]
    ["Next Chapter" bible-lookup-next-chapter]
    ["Previous Chapter" bible-lookup-previous-chapter]
    "---"
    ["Copy Verse" bible-lookup-copy-verse
     :active (get-text-property (point) 'bible-lookup-reference)]
    ["Copy Reference" bible-lookup-copy-reference
     :active (get-text-property (point) 'bible-lookup-reference)]
    ["Commentary" bible-lookup-commentary]
    ["Search..." bible-lookup-search]
    "---"
    ["Quit" bible-lookup-quit]))

(define-derived-mode bible-lookup-mode special-mode "Bible"
  "Major mode for reading the local Bible text.
\\{bible-lookup-mode-map}"
  (setq truncate-lines nil)
  (visual-line-mode 1))

(defun bible-lookup--insert-verse (book chapter verse text)
  "Insert TEXT of BOOK CHAPTER:VERSE as one line, and return its start.
The line's prefix is the verse number."
  (let ((beg (point)))
    (insert (propertize (format "%3d " verse) 'face 'bible-lookup-verse-number)
            text "\n")
    (add-text-properties
     beg (point)
     (list 'bible-lookup-reference (format "%s %d:%d" book chapter verse)
           'bible-lookup-text text
           'wrap-prefix "    "))
    beg))

(defun bible-lookup--insert-passage (ref)
  "Insert the whole chapters covered by parsed reference REF.
Highlight the verses REF names, and return the position of the
first of them, or nil if REF names whole chapters."
  (pcase-let ((`(,book ,ch1 ,v1 ,ch2 ,v2) ref)
              (first nil))
    (dolist (ch (number-sequence ch1 ch2))
      (let ((verses (aref (bible-lookup--chapters book) (1- ch))))
        (insert (propertize (format "%s %d" book ch)
                            'face 'bible-lookup-chapter-heading)
                "\n\n")
        (dotimes (i (length verses))
          (let* ((v (1+ i))
                 (beg (bible-lookup--insert-verse book ch v (aref verses i))))
            (when (and v1
                       (or (> ch ch1) (>= v v1))
                       (or (< ch ch2) (<= v v2)))
              (add-face-text-property beg (1- (point)) 'bible-lookup-highlight t)
              (unless first
                (setq first beg)))))
        (insert "\n")))
    first))

(defun bible-lookup--reader-buffer ()
  "Return the reader buffer a lookup should use.
That is the current buffer if it is a reader, else the most
recently selected reader, else a new one."
  (or (and (derived-mode-p 'bible-lookup-mode) (current-buffer))
      (catch 'found
        (dolist (buffer (buffer-list))
          (when (eq (buffer-local-value 'major-mode buffer) 'bible-lookup-mode)
            (throw 'found buffer))))
      (get-buffer-create (format "*%s*" bible-lookup-local-version))))

(defun bible-lookup--local-display (ref &optional action buffer)
  "Show parsed reference REF in a reader buffer and select it.
ACTION is a `display-buffer' action, defaulting to
`bible-lookup--display-action'.  BUFFER defaults to
`bible-lookup--reader-buffer'."
  (let* ((ref (bible-lookup--resolve ref))
         (buffer (or buffer (bible-lookup--reader-buffer)))
         first)
    (with-current-buffer buffer
      (unless (derived-mode-p 'bible-lookup-mode)
        (bible-lookup-mode))
      (let ((inhibit-read-only t))
        (erase-buffer)
        (setq first (bible-lookup--insert-passage ref)))
      (setq bible-lookup--displayed ref
            header-line-format (format " %s (%s)"
                                       (bible-lookup--format-reference ref)
                                       bible-lookup-local-version)))
    (pop-to-buffer buffer (or action bible-lookup--display-action))
    (goto-char (or first (point-min)))
    ;; Show a couple of lines of context above the requested verse.
    (set-window-start nil (save-excursion (forward-line -2) (point)))
    (bible-lookup--commentary-follow ref)))

(defun bible-lookup--local-show (reference &optional action buffer)
  "Show REFERENCE, a string such as \"John 3:16\", in a reader buffer.
ACTION and BUFFER are as for `bible-lookup--local-display'."
  (bible-lookup--local-display
   (or (bible-lookup--parse-reference reference)
       (user-error "Cannot parse reference: %s" reference))
   action buffer))

(defun bible-lookup--show (reference version)
  "Show REFERENCE in VERSION, a translation code or nil for the default.
Use the local reader or BibleGateway per `bible-lookup-backend'."
  (if (bible-lookup--use-local-p version)
      (bible-lookup--local-show reference)
    (let ((bible-lookup-version (or version bible-lookup-version)))
      (browse-url (bible-lookup--build-url reference)))))

(defun bible-lookup--offset-chapter (book ch delta count)
  "Return (BOOK . CHAPTER) for the chapter DELTA after BOOK CH.
DELTA is 1 or -1.  Crosses into the next or previous book.  COUNT
is a function returning the number of chapters in a book."
  (let ((ch (+ ch delta))
        (index (- (length bible-lookup--book-names)
                  (length (member book bible-lookup--book-names)))))
    (cond
     ((< ch 1)
      (when (= index 0)
        (user-error "Beginning of the Bible"))
      (setq book (nth (1- index) bible-lookup--book-names)
            ch (funcall count book)))
     ((> ch (funcall count book))
      (setq book (nth (1+ index) bible-lookup--book-names)
            ch 1)
      (unless book
        (user-error "End of the Bible"))))
    (cons book ch)))

(defun bible-lookup--step-chapter (delta)
  "Show the chapter DELTA chapters after the one displayed.
DELTA is 1 or -1.  Crosses into the next or previous book."
  (unless bible-lookup--displayed
    (user-error "No passage displayed"))
  (pcase-let* ((`(,book ,ch1 ,_ ,ch2 ,_) bible-lookup--displayed)
               (`(,book . ,ch)
                (bible-lookup--offset-chapter
                 book (if (> delta 0) ch2 ch1) delta
                 (lambda (b) (length (bible-lookup--chapters b))))))
    (bible-lookup--local-display (list book ch nil ch nil)
                                 '(display-buffer-same-window)
                                 (current-buffer))))

(defun bible-lookup-next-chapter ()
  "Show the next chapter in the local Bible reader."
  (interactive)
  (bible-lookup--step-chapter 1))

(defun bible-lookup-previous-chapter ()
  "Show the previous chapter in the local Bible reader."
  (interactive)
  (bible-lookup--step-chapter -1))

;;;###autoload
(defun bible-lookup-new-reader (reference)
  "Show REFERENCE in a new local reader buffer, in another window.
Use this to read two passages side by side.  Later lookups go to
the reader you are in, or else the reader used most recently.
Interactively, prompt for the reference, defaulting to the verse
at point or the passage shown in the current reader."
  (interactive
   (let ((default (or (get-text-property (point) 'bible-lookup-reference)
                      (and bible-lookup--displayed
                           (bible-lookup--format-reference
                            bible-lookup--displayed))
                      (bible-lookup--reference-at-point))))
     (list (completing-read
            (format "Bible reference (%s, new reader)%s: "
                    bible-lookup-local-version
                    (if default (format " (default %s)" default) ""))
            #'bible-lookup--completion-table
            nil nil nil 'bible-lookup-history default))))
  (when (string-blank-p reference)
    (user-error "No reference given"))
  (bible-lookup--local-show
   (string-trim reference)
   '((display-buffer-pop-up-window display-buffer-use-some-window)
     (inhibit-same-window . t))
   (generate-new-buffer (format "*%s*" bible-lookup-local-version))))

(defun bible-lookup-quit ()
  "Quit the selected window and kill its buffer."
  (interactive)
  (quit-window t))

(defun bible-lookup-copy-verse ()
  "Copy the verse at point to the kill ring, followed by its reference."
  (interactive)
  (let ((reference (get-text-property (point) 'bible-lookup-reference))
        (text (get-text-property (point) 'bible-lookup-text)))
    (unless reference
      (user-error "No verse at point"))
    (kill-new (format "%s (%s %s)" text reference bible-lookup-local-version))
    (message "Copied verse %s" reference)))

(defun bible-lookup-copy-reference ()
  "Copy the reference of the verse at point, such as \"John 3:16\"."
  (interactive)
  (let ((reference (get-text-property (point) 'bible-lookup-reference)))
    (unless reference
      (user-error "No verse at point"))
    (kill-new reference)
    (message "Copied %s" reference)))

;;;; Local backend: search

(defvar bible-lookup-search-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") #'bible-lookup-search-goto)
    (define-key map "n" #'next-line)
    (define-key map "p" #'previous-line)
    (define-key map "s" #'bible-lookup-search)
    (define-key map "w" #'bible-lookup-copy-verse)
    (define-key map "W" #'bible-lookup-copy-reference)
    (define-key map "c" #'bible-lookup-commentary)
    (define-key map "q" #'bible-lookup-quit)
    map)
  "Keymap for `bible-lookup-search-mode'.")

(easy-menu-define bible-lookup-search-mode-menu bible-lookup-search-mode-map
  "Menu for `bible-lookup-search-mode'."
  '("Bible-Search"
    ["Go to Verse" bible-lookup-search-goto
     :active (get-text-property (point) 'bible-lookup-reference)]
    ["Next Result" next-line]
    ["Previous Result" previous-line]
    "---"
    ["Copy Verse" bible-lookup-copy-verse
     :active (get-text-property (point) 'bible-lookup-reference)]
    ["Copy Reference" bible-lookup-copy-reference
     :active (get-text-property (point) 'bible-lookup-reference)]
    ["Commentary" bible-lookup-commentary
     :active (get-text-property (point) 'bible-lookup-reference)]
    ["Search..." bible-lookup-search]
    ["Look Up Reference..." bible-lookup]
    "---"
    ["Quit" bible-lookup-quit]))

(define-derived-mode bible-lookup-search-mode special-mode "Bible-Search"
  "Major mode for local Bible search results.
\\{bible-lookup-search-mode-map}"
  (setq truncate-lines nil)
  (visual-line-mode 1))

(defun bible-lookup--search-regexp (query)
  "Return a regexp matching QUERY as whole words.
A straight or curly apostrophe in QUERY matches either."
  (concat (if (string-match-p "\\`\\w" query) "\\b" "")
          (replace-regexp-in-string "['’]" "['’]" (regexp-quote query) t t)
          (if (string-match-p "\\w\\'" query) "\\b" "")))

(defun bible-lookup--local-search (query)
  "Show verses of the local text containing QUERY, ignoring case."
  (let ((regexp (bible-lookup--search-regexp query))
        (case-fold-search t)
        (hits nil))
    (dolist (book bible-lookup--book-names)
      (let ((chapters (bible-lookup--chapters book)))
        (dotimes (c (length chapters))
          (let ((verses (aref chapters c)))
            (dotimes (v (length verses))
              (when (string-match regexp (aref verses v))
                (push (list book (1+ c) (1+ v) (aref verses v)) hits)))))))
    (setq hits (nreverse hits))
    (if (null hits)
        (message "No verses contain \"%s\"" query)
      (let ((buffer (get-buffer-create
                     (format "*%s search*" bible-lookup-local-version))))
        (with-current-buffer buffer
          (bible-lookup-search-mode)
          (let ((inhibit-read-only t))
            (erase-buffer)
            (dolist (hit hits)
              (pcase-let* ((`(,book ,ch ,v ,text) hit)
                           (reference (format "%s %d:%d" book ch v))
                           (shown (copy-sequence text))
                           (start 0)
                           (beg (point)))
                (while (string-match regexp shown start)
                  (add-face-text-property (match-beginning 0) (match-end 0)
                                          'bible-lookup-match t shown)
                  (setq start (match-end 0)))
                (insert (propertize reference 'face 'bible-lookup-reference)
                        "  " shown "\n")
                (add-text-properties beg (point)
                                     (list 'bible-lookup-reference reference
                                           'bible-lookup-text text
                                           'wrap-prefix "    ")))))
          (goto-char (point-min))
          (setq header-line-format
                (format " %d verse%s containing \"%s\" (%s)"
                        (length hits) (if (= (length hits) 1) "" "s")
                        query bible-lookup-local-version)))
        (pop-to-buffer buffer bible-lookup--display-action)))))

(defun bible-lookup-search-goto ()
  "Show the verse of the search result at point in the reader."
  (interactive)
  (let ((reference (get-text-property (point) 'bible-lookup-reference)))
    (unless reference
      (user-error "No search result at point"))
    (bible-lookup--local-show
     reference
     '((display-buffer-reuse-window display-buffer-use-some-window)
       (inhibit-same-window . t)))))

;;;; Commentary: data

(defvar bible-lookup--commentary-index nil
  "Hash table mapping book names to vectors of commentary rows.
Element 0 of a book's vector lists its introduction, and element N
the rows touching chapter N, in order.  A row is a list (CH1 V1 CH2
V2 TITLE START END); START and END delimit its paragraphs in
`bible-lookup--commentary-data'.  Loaded on first use.")

(defvar bible-lookup--commentary-index-file nil
  "File `bible-lookup--commentary-index' was loaded from.")

(defconst bible-lookup--commentary-data " *bible-lookup-commentary-data*"
  "Name of the hidden buffer holding `bible-lookup-commentary-file'.")

(defun bible-lookup--commentary-load ()
  "Return the commentary index, loading the commentary if needed."
  (unless (and bible-lookup--commentary-index
               (equal bible-lookup--commentary-index-file
                      bible-lookup-commentary-file)
               (get-buffer bible-lookup--commentary-data))
    (let ((file bible-lookup-commentary-file)
          (books (make-hash-table :test #'equal)))
      (unless (file-readable-p file)
        (user-error "Commentary not found: %s" file))
      (message "Loading commentary...")
      (with-current-buffer (get-buffer-create bible-lookup--commentary-data)
        (buffer-disable-undo)
        (erase-buffer)
        (let ((coding-system-for-read 'utf-8))
          (insert-file-contents file))
        (goto-char (point-min))
        ;; First collect each book's rows, newest first.
        (while (re-search-forward
                (concat "^\\([^\t\n]+\\)\t\\([0-9]+\\)\t\\([0-9]+\\)"
                        "\t\\([0-9]+\\)\t\\([0-9]+\\)\t\\([^\t\n]*\\)")
                nil t)
          (push (list (string-to-number (match-string 2))
                      (string-to-number (match-string 3))
                      (string-to-number (match-string 4))
                      (string-to-number (match-string 5))
                      (match-string-no-properties 6)
                      (match-end 0) (line-end-position))
                (gethash (match-string-no-properties 1) books))
          (forward-line 1)))
      ;; Then file each row under every chapter it touches.
      (maphash
       (lambda (book rows)
         (let ((chapters (make-vector
                          (1+ (apply #'max (mapcar #'cl-third rows))) nil)))
           (dolist (row rows)
             (dolist (ch (number-sequence (car row) (nth 2 row)))
               (push row (aref chapters ch))))
           (puthash book chapters books)))
       books)
      (setq bible-lookup--commentary-index books
            bible-lookup--commentary-index-file file)
      (message "Loading commentary...done")))
  bible-lookup--commentary-index)

(defun bible-lookup--commentary-chapters (book)
  "Return the vector of commentary rows for BOOK; see the index."
  (or (gethash book (bible-lookup--commentary-load))
      (user-error "%s is not in %s" book bible-lookup-commentary-file)))

(defun bible-lookup--commentary-count (book)
  "Return the number of chapters of BOOK in the commentary."
  (1- (length (bible-lookup--commentary-chapters book))))

;;;; Commentary: buffer

(defvar bible-lookup--commentary-following t
  "Non-nil if a visible commentary follows the reader.
Bound to nil while the commentary itself shows a passage.")

(defvar-local bible-lookup--commentary-displayed nil
  "Book and chapter shown in this commentary buffer, as (BOOK . CHAPTER).
CHAPTER 0 is the book introduction.")

(defvar-local bible-lookup--commentary-sections nil
  "List of (POSITION CH1 V1 CH2 V2) for the sections shown, in order.")

(define-button-type 'bible-lookup-commentary-reference
  'follow-link t
  'help-echo "mouse-2, RET: show this passage"
  'action (lambda (button)
            (bible-lookup--commentary-visit
             (button-get button 'bible-lookup-reference))))

(defvar bible-lookup-commentary-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map "n" #'bible-lookup-commentary-next-section)
    (define-key map "p" #'bible-lookup-commentary-previous-section)
    (define-key map "N" #'bible-lookup-commentary-next-chapter)
    (define-key map "P" #'bible-lookup-commentary-previous-chapter)
    (define-key map "v" #'bible-lookup-commentary-show-passage)
    (define-key map "i" #'bible-lookup-commentary-introduction)
    (define-key map "g" #'bible-lookup-commentary)
    (define-key map (kbd "TAB") #'forward-button)
    (define-key map (kbd "<backtab>") #'backward-button)
    (define-key map "q" #'bible-lookup-quit)
    map)
  "Keymap for `bible-lookup-commentary-mode'.")

(easy-menu-define bible-lookup-commentary-mode-menu
  bible-lookup-commentary-mode-map
  "Menu for `bible-lookup-commentary-mode'."
  '("Commentary"
    ["Commentary on..." bible-lookup-commentary]
    ["Show Passage" bible-lookup-commentary-show-passage]
    ["Book Introduction" bible-lookup-commentary-introduction]
    "---"
    ["Next Section" bible-lookup-commentary-next-section]
    ["Previous Section" bible-lookup-commentary-previous-section]
    ["Next Chapter" bible-lookup-commentary-next-chapter]
    ["Previous Chapter" bible-lookup-commentary-previous-chapter]
    "---"
    ["Quit" bible-lookup-quit]))

(define-derived-mode bible-lookup-commentary-mode special-mode "Commentary"
  "Major mode for reading the bundled Bible commentary.
Cross-references are buttons that show the passage in the reader.
\\{bible-lookup-commentary-mode-map}"
  (setq truncate-lines nil)
  (visual-line-mode 1))

(defun bible-lookup--commentary-markup (beg end)
  "Render the commentary markup between BEG and END.
Turns {TARGET|TEXT} into a button and _TEXT_ and *TEXT* into
italic and bold, removing the delimiters."
  (save-excursion
    (let ((end (copy-marker end)))
      (goto-char beg)
      (while (re-search-forward "{\\([^|}\n]*\\)|\\([^}\n]*\\)}" end t)
        (let ((target (match-string-no-properties 1))
              (start (match-beginning 0)))
          (replace-match (match-string-no-properties 2) t t)
          (make-text-button start (point)
                            'type 'bible-lookup-commentary-reference
                            'face 'button
                            'bible-lookup-reference target
                            'help-echo target)))
      (dolist (markup '(("_" . italic) ("*" . bold)))
        (goto-char beg)
        (while (re-search-forward
                (let ((delim (regexp-quote (car markup))))
                  (concat delim "[^" (car markup) "\n]*" delim))
                end t)
          ;; Delete the delimiters one at a time to keep the
          ;; properties (buttons) of the text between them.
          (let ((start (match-beginning 0))
                (stop (copy-marker (match-end 0))))
            (delete-region (1- stop) stop)
            (delete-region start (1+ start))
            (add-face-text-property start stop (cdr markup) t)
            (goto-char stop)))))))

(defun bible-lookup--commentary-insert-row (row)
  "Insert the paragraphs of commentary ROW, rendering their markup."
  (let ((text (with-current-buffer bible-lookup--commentary-data
                (buffer-substring-no-properties (nth 5 row) (nth 6 row)))))
    (dolist (para (split-string text "\t" t))
      (let ((beg (point)))
        (insert para "\n\n")
        (bible-lookup--commentary-markup beg (point))))))

(defun bible-lookup--commentary-heading (row)
  "Return the heading for section ROW, such as \"Verses 1-21 · Title\"."
  (pcase-let ((`(,ch1 ,v1 ,ch2 ,v2 ,title . ,_) row))
    (concat (cond ((/= ch1 ch2) (format "Verses %d:%d–%d:%d" ch1 v1 ch2 v2))
                  ((= v1 v2) (format "Verse %d" v1))
                  (t (format "Verses %d–%d" v1 v2)))
            (if (string-empty-p title) "" (concat " · " title)))))

(defun bible-lookup--commentary-render (book ch)
  "Fill the current buffer with the commentary on BOOK chapter CH.
CH 0 means the book introduction."
  (let ((rows (aref (bible-lookup--commentary-chapters book) ch))
        (inhibit-read-only t)
        (sections nil))
    (erase-buffer)
    (if (= ch 0)
        (insert (propertize (format "Introduction to %s" book)
                            'face 'bible-lookup-chapter-heading)
                "\n\n")
      (insert (propertize (format "%s %d" book ch)
                          'face 'bible-lookup-chapter-heading)
              "\n\n")
      (when (and (= ch 1) (aref (bible-lookup--commentary-chapters book) 0))
        (insert-text-button (format "Introduction to %s" book)
                            'action (lambda (_)
                                      (bible-lookup-commentary-introduction)))
        (insert "\n\n")))
    (dolist (row rows)
      (if (= (nth 1 row) 0)
          (bible-lookup--commentary-insert-row row)
        (let ((beg (point)))
          (push (cons beg (cl-subseq row 0 4)) sections)
          (insert (propertize (bible-lookup--commentary-heading row)
                              'face 'bible-lookup-commentary-heading)
                  "\n\n")
          (bible-lookup--commentary-insert-row row)
          (put-text-property beg (point) 'bible-lookup-commentary-section
                             (cons book (cl-subseq row 0 4))))))
    (setq bible-lookup--commentary-displayed (cons book ch)
          bible-lookup--commentary-sections (nreverse sections)
          header-line-format
          (format " %s (%s)"
                  (if (= ch 0) (format "%s: introduction" book)
                    (format "%s %d" book ch))
                  bible-lookup-commentary-name))))

(defun bible-lookup--commentary-position (ch verse)
  "Return the start of the shown section covering CH:VERSE, or nil."
  (car (cl-find-if (lambda (s)
                     (pcase-let ((`(,_ ,ch1 ,v1 ,ch2 ,v2) s))
                       (and (or (> ch ch1) (and (= ch ch1) (>= verse v1)))
                            (or (< ch ch2) (and (= ch ch2) (<= verse v2))))))
                   bible-lookup--commentary-sections)))

(defun bible-lookup--commentary-display (book ch &optional verse select)
  "Show the commentary on BOOK chapter CH, at the section on VERSE.
CH 0 means the book introduction.  With SELECT, display the
buffer in another window and select it; otherwise only update
the buffer and any window already showing it."
  (let ((count (bible-lookup--commentary-count book))
        (buffer (get-buffer-create
                 (format "*%s*" bible-lookup-commentary-code)))
        pos)
    (when (> ch count)
      (user-error "%s has %d chapter%s" book count (if (= count 1) "" "s")))
    (with-current-buffer buffer
      (unless (derived-mode-p 'bible-lookup-commentary-mode)
        (bible-lookup-commentary-mode))
      (unless (equal bible-lookup--commentary-displayed (cons book ch))
        (bible-lookup--commentary-render book ch))
      (setq pos (or (and verse (bible-lookup--commentary-position ch verse))
                    (point-min)))
      (goto-char pos))
    (when select
      (pop-to-buffer buffer
                     (if (eq (current-buffer) buffer)
                         '(display-buffer-same-window)
                       '((display-buffer-reuse-window
                          display-buffer-pop-up-window
                          display-buffer-use-some-window)
                         (inhibit-same-window . t)))))
    (let ((window (get-buffer-window buffer)))
      (when window
        (set-window-point window pos)
        (set-window-start window pos)))))

(defun bible-lookup--commentary-follow (ref)
  "Move a visible commentary buffer to parsed reference REF.
Called when the reader shows REF."
  (let ((buffer (get-buffer (format "*%s*" bible-lookup-commentary-code))))
    (when (and bible-lookup--commentary-following
               buffer (get-buffer-window buffer))
      (pcase-let ((`(,book ,ch1 ,v1 . ,_) ref))
        (bible-lookup--commentary-display book ch1 v1)))))

(defun bible-lookup--commentary-visit (reference)
  "Show REFERENCE, a string, from the commentary.
Use the reader or BibleGateway per `bible-lookup-backend', keeping
the commentary selected and where it is."
  (let ((window (selected-window))
        (bible-lookup--commentary-following nil))
    (if (bible-lookup--use-local-p nil)
        (bible-lookup--local-show
         reference
         '((display-buffer-reuse-window
            display-buffer-pop-up-window
            display-buffer-use-some-window)
           (inhibit-same-window . t)))
      (bible-lookup--show reference nil))
    (when (window-live-p window)
      (select-window window))))

(defun bible-lookup--commentary-section-at-point ()
  "Return the section at point as a reference string, or nil."
  (let ((section (get-text-property (point) 'bible-lookup-commentary-section)))
    (and section (bible-lookup--format-reference section))))

;;;; Commentary: commands

;;;###autoload
(defun bible-lookup-commentary (reference)
  "Show Matthew Henry's commentary on REFERENCE and select it.
The commentary buffer shows the whole chapter, starting at the
section on the verse REFERENCE names.  While it is visible, it
follows the reader to whatever passage that shows.
Interactively, in the reader or search results use the verse at
point, or the passage shown; elsewhere, or with a prefix argument,
prompt for the reference."
  (interactive
   (list (or (and (not current-prefix-arg)
                  (derived-mode-p 'bible-lookup-mode 'bible-lookup-search-mode)
                  (or (get-text-property (point) 'bible-lookup-reference)
                      (and bible-lookup--displayed
                           (bible-lookup--format-reference
                            bible-lookup--displayed))))
             (let ((default (or (bible-lookup--reference-at-point)
                                (bible-lookup--commentary-section-at-point))))
               (completing-read
                (format "Commentary on%s: "
                        (if default (format " (default %s)" default) ""))
                #'bible-lookup--completion-table
                nil nil nil 'bible-lookup-history default)))))
  (when (string-blank-p reference)
    (user-error "No reference given"))
  (pcase-let ((`(,book ,ch1 ,v1 . ,_)
               (or (bible-lookup--parse-reference reference)
                   (user-error "Cannot parse reference: %s" reference))))
    (when (< ch1 1)
      (user-error "No chapter %d in %s" ch1 book))
    (bible-lookup--commentary-display book ch1 v1 t)))

(defun bible-lookup-commentary-introduction ()
  "Show the commentary's introduction to the book being shown."
  (interactive)
  (unless bible-lookup--commentary-displayed
    (user-error "No commentary displayed"))
  (bible-lookup--commentary-display (car bible-lookup--commentary-displayed)
                                    0 nil t))

(defun bible-lookup--commentary-step-section (delta)
  "Move to the start of the section DELTA sections away (1 or -1)."
  (let* ((starts (mapcar #'car bible-lookup--commentary-sections))
         (target (if (> delta 0)
                     (cl-find-if (lambda (p) (> p (point))) starts)
                   (cl-find-if (lambda (p) (< p (point))) (reverse starts)))))
    (unless target
      (user-error "No %s section in this chapter"
                  (if (> delta 0) "next" "previous")))
    (goto-char target)
    (set-window-start nil target)))

(defun bible-lookup-commentary-next-section ()
  "Move to the next section of the commentary."
  (interactive)
  (bible-lookup--commentary-step-section 1))

(defun bible-lookup-commentary-previous-section ()
  "Move to the previous section of the commentary."
  (interactive)
  (bible-lookup--commentary-step-section -1))

(defun bible-lookup--commentary-step-chapter (delta)
  "Show the commentary DELTA chapters away (1 or -1), crossing books."
  (unless bible-lookup--commentary-displayed
    (user-error "No commentary displayed"))
  (pcase-let ((`(,book . ,ch)
               (bible-lookup--offset-chapter
                (car bible-lookup--commentary-displayed)
                (cdr bible-lookup--commentary-displayed)
                delta #'bible-lookup--commentary-count)))
    (bible-lookup--commentary-display book ch nil t)))

(defun bible-lookup-commentary-next-chapter ()
  "Show the commentary on the next chapter."
  (interactive)
  (bible-lookup--commentary-step-chapter 1))

(defun bible-lookup-commentary-previous-chapter ()
  "Show the commentary on the previous chapter."
  (interactive)
  (bible-lookup--commentary-step-chapter -1))

(defun bible-lookup-commentary-show-passage ()
  "Show the passage of the section at point, keeping the commentary selected.
Outside any section, show the whole chapter."
  (interactive)
  (unless bible-lookup--commentary-displayed
    (user-error "No commentary displayed"))
  (bible-lookup--commentary-visit
   (or (bible-lookup--commentary-section-at-point)
       (pcase-let ((`(,book . ,ch) bible-lookup--commentary-displayed))
         (if (= ch 0) book (format "%s %d" book ch))))))

;;;; Commands

;;;###autoload
(defun bible-lookup (reference &optional version)
  "Look up REFERENCE on BibleGateway in the default browser.
REFERENCE may name a chapter and verse (\"Genesis 1:1\"), a verse
range (\"John 3:16-17\"), or just a chapter (\"Psalm 23\").
Interactively, prompt for the reference in the minibuffer with
completion on book names, defaulting to the reference at point.
Optional argument VERSION overrides `bible-lookup-version' for
this lookup; interactively, a prefix argument (\\[universal-argument]) prompts
for it.  With `bible-lookup-backend' set to `local', show the
passage in the local KJV reader instead."
  (interactive
   (let* ((version (and current-prefix-arg
                        (bible-lookup--read-version nil bible-lookup-version)))
          (default (bible-lookup--reference-at-point)))
     (list (completing-read
            (format "Bible reference (%s)%s: "
                    (bible-lookup--version-label version)
                    (if default (format " (default %s)" default) ""))
            #'bible-lookup--completion-table
            nil nil nil 'bible-lookup-history default)
           version)))
  (when (string-blank-p reference)
    (user-error "No reference given"))
  (bible-lookup--show (string-trim reference) version))

;;;###autoload
(defun bible-lookup-at-point (&optional version)
  "Look up the Bible reference at point on BibleGateway.
Signal an error if no reference is found under the cursor.
Optional argument VERSION overrides `bible-lookup-version' for
this lookup; interactively, a prefix argument (\\[universal-argument]) prompts
for it.  Honors `bible-lookup-backend' like `bible-lookup'."
  (interactive
   (list (and current-prefix-arg
              (bible-lookup--read-version nil bible-lookup-version))))
  (let ((reference (bible-lookup--reference-at-point)))
    (unless reference
      (user-error "No Bible reference at point"))
    (add-to-history 'bible-lookup-history reference)
    (bible-lookup--show reference version)))

;;;###autoload
(defun bible-lookup-again (&optional version)
  "Reopen the most recently looked-up Bible reference.
Optional argument VERSION overrides `bible-lookup-version' for
this lookup; interactively, a prefix argument (\\[universal-argument]) prompts
for it, making it easy to reread the same passage in another
translation.  Honors `bible-lookup-backend' like `bible-lookup'."
  (interactive
   (list (and current-prefix-arg
              (bible-lookup--read-version nil bible-lookup-version))))
  (unless bible-lookup-history
    (user-error "No previous lookup"))
  (bible-lookup--show (car bible-lookup-history) version))

;;;###autoload
(defun bible-lookup-parallel (reference version-a version-b)
  "Look up REFERENCE in two translations side by side on BibleGateway.
VERSION-A and VERSION-B are the translation codes to compare,
e.g. \"KJV\" and \"ESV\".  Interactively, prompt for the
reference (defaulting to the reference at point) and both
translations."
  (interactive
   (let ((default (bible-lookup--reference-at-point)))
     (list (completing-read
            (format "Bible reference%s: "
                    (if default (format " (default %s)" default) ""))
            #'bible-lookup--completion-table
            nil nil nil 'bible-lookup-history default)
           (bible-lookup--read-version
            (format "First translation (default %s): " bible-lookup-version)
            bible-lookup-version)
           (bible-lookup--read-version "Second translation: "))))
  (when (string-blank-p reference)
    (user-error "No reference given"))
  (when (or (string-blank-p version-a) (string-blank-p version-b))
    (user-error "Two translations are required"))
  (browse-url (bible-lookup--build-url (string-trim reference)
                                       (list version-a version-b))))

;;;###autoload
(defun bible-lookup-search (query &optional version)
  "Search BibleGateway for QUERY, a word or phrase (\"in Christ\").
Unlike `bible-lookup', this is a keyword search across the whole
text, not a reference lookup.  Optional argument VERSION overrides
`bible-lookup-version' for this search; interactively, a prefix
argument (\\[universal-argument]) prompts for it.  With
`bible-lookup-backend' set to `local', list the matching verses
of the local KJV instead; QUERY then matches as an exact phrase
of whole words, ignoring case."
  (interactive
   (let* ((version (and current-prefix-arg
                        (bible-lookup--read-version nil bible-lookup-version)))
          (default (bible-lookup--region-string)))
     (list (read-string
            (format "Bible search (%s)%s: "
                    (bible-lookup--version-label version)
                    (if default (format " (default %s)" default) ""))
            nil 'bible-lookup-search-history default)
           version)))
  (when (string-blank-p query)
    (user-error "No search query given"))
  (if (bible-lookup--use-local-p version)
      (bible-lookup--local-search (string-trim query))
    (browse-url
     (concat bible-lookup-search-url
             "?quicksearch=" (url-hexify-string (string-trim query))
             "&version=" (url-hexify-string (or version bible-lookup-version))))))

;;;###autoload
(defun bible-lookup-search-at-point (&optional version)
  "Search BibleGateway for the word at point.
Signal an error if there is no word under the cursor.  Optional
argument VERSION overrides `bible-lookup-version' for this
search; interactively, a prefix argument (\\[universal-argument]) prompts for
it."
  (interactive
   (list (and current-prefix-arg
              (bible-lookup--read-version nil bible-lookup-version))))
  (let ((word (thing-at-point 'word t)))
    (unless word
      (user-error "No word at point"))
    (add-to-history 'bible-lookup-search-history word)
    (bible-lookup-search word version)))

(defun bible-lookup--build-lexicon-url (term &optional version)
  "Return the Blue Letter Bible lexicon search URL for TERM.
Optional VERSION overrides `bible-lookup-version'."
  (concat bible-lookup-lexicon-url
          "?Criteria=" (url-hexify-string term)
          "&t=" (url-hexify-string (or version bible-lookup-version))
          "&lexcSt=2"
          "#s=s_lexiconc"))

;;;###autoload
(defun bible-lookup-lexicon (term &optional version)
  "Search the Blue Letter Bible lexical concordance for TERM.
TERM is an English word or phrase (\"buckler\"); the results link
each occurrence to its underlying Hebrew or Greek word.  Optional
argument VERSION overrides `bible-lookup-version' for this search;
interactively, a prefix argument (\\[universal-argument]) prompts for it."
  (interactive
   (let ((version (and current-prefix-arg
                       (bible-lookup--read-version nil bible-lookup-version))))
     (list (read-string
            (format "Lexicon search (%s): " (or version bible-lookup-version))
            nil 'bible-lookup-lexicon-history)
           version)))
  (when (string-blank-p term)
    (user-error "No search term given"))
  (browse-url (bible-lookup--build-lexicon-url (string-trim term) version)))

;;;###autoload
(defun bible-lookup-lexicon-at-point (&optional version)
  "Search the Blue Letter Bible lexical concordance for the word at point.
Signal an error if there is no word under the cursor.  Optional
argument VERSION overrides `bible-lookup-version' for this search;
interactively, a prefix argument (\\[universal-argument]) prompts for it."
  (interactive
   (list (and current-prefix-arg
              (bible-lookup--read-version nil bible-lookup-version))))
  (let ((word (thing-at-point 'word t)))
    (unless word
      (user-error "No word at point"))
    (add-to-history 'bible-lookup-lexicon-history word)
    (bible-lookup-lexicon word version)))

(provide 'bible-lookup)
;;; bible-lookup.el ends here
