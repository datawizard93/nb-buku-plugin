#!/usr/bin/env bash
#
# Isolated test suite for buku.nb-plugin.
#
# All tests run with a temporary NB_DIR and XDG_DATA_HOME, so neither the real
# nb notebooks nor the real buku database are read or modified.
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN="${ROOT_DIR}/buku.nb-plugin"

for tool in nb buku python3 git find grep sed; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    printf 'Missing required test tool: %s\n' "${tool}" >&2
    exit 2
  fi
done

if [[ ! -f "${PLUGIN}" ]]; then
  printf 'Plugin not found: %s\n' "${PLUGIN}" >&2
  exit 2
fi

TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/nb-buku-plugin-test.XXXXXX")"
cleanup() {
  # Make sure a locked test database never prevents temp cleanup.
  rm -rf "${TEST_ROOT}" 2>/dev/null || true
}
trap cleanup EXIT

export NB_DIR="${TEST_ROOT}/nb"
export XDG_DATA_HOME="${TEST_ROOT}/xdg-data"
export XDG_CONFIG_HOME="${TEST_ROOT}/xdg-config"
unset NB_BUKU_DEFAULT_NOTEBOOK 2>/dev/null || true
unset NB_BUKU_BUKU_BIN 2>/dev/null || true

# Safety checks: fail loudly if isolation was somehow lost.
case "${NB_DIR}" in
  "${TEST_ROOT}"/*) ;;
  *) printf 'Refusing to run: NB_DIR is not inside TEST_ROOT\n' >&2; exit 2 ;;
esac
case "${XDG_DATA_HOME}" in
  "${TEST_ROOT}"/*) ;;
  *) printf 'Refusing to run: XDG_DATA_HOME is not inside TEST_ROOT\n' >&2; exit 2 ;;
esac

mkdir -p "${NB_DIR}" "${XDG_DATA_HOME}" "${XDG_CONFIG_HOME}"

# Deterministic git identity for throwaway test commits.
export GIT_AUTHOR_NAME="nb-buku-test"
export GIT_AUTHOR_EMAIL="nb-buku-test@example.invalid"
export GIT_COMMITTER_NAME="nb-buku-test"
export GIT_COMMITTER_EMAIL="nb-buku-test@example.invalid"

PASS_COUNT=0
FAIL_COUNT=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  FAIL_COUNT=$((FAIL_COUNT + 1))
  exit 1
}

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'ok - %s\n' "$*"
}

section() {
  printf '\n== %s ==\n' "$*"
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  if [[ "${expected}" != "${actual}" ]]; then
    fail "${label}: expected [${expected}], got [${actual}]"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if [[ "${haystack}" != *"${needle}"* ]]; then
    fail "${label}: expected output to contain [${needle}], got [${haystack}]"
  fi
}

assert_file_exists() {
  local path="$1"
  local label="$2"
  [[ -f "${path}" ]] || fail "${label}: file not found: ${path}"
}

assert_file_contains() {
  local file="$1"
  local needle="$2"
  local label="$3"
  [[ -f "${file}" ]] || fail "${label}: file not found: ${file}"
  if ! grep -qF -- "${needle}" "${file}"; then
    fail "${label}: ${file} does not contain [${needle}]"
  fi
}

assert_file_not_contains() {
  local file="$1"
  local needle="$2"
  local label="$3"
  [[ -f "${file}" ]] || fail "${label}: file not found: ${file}"
  if grep -qF -- "${needle}" "${file}"; then
    fail "${label}: ${file} unexpectedly contains [${needle}]"
  fi
}

nb_bookmark_count() {
  local root="$1"
  find "${root}" -type f -name '*.bookmark.md' -not -path '*/.git/*' | wc -l | tr -d ' '
}

nb_file_for_url() {
  local root="$1"
  local url="$2"
  find "${root}" -type f -name '*.bookmark.md' -not -path '*/.git/*' \
    -exec grep -lFx -- "<${url}>" {} + 2>/dev/null | sort | head -n 1 || true
}

require_nb_file() {
  local root="$1"
  local url="$2"
  local label="$3"
  local file=""
  file="$(nb_file_for_url "${root}" "${url}")"
  [[ -n "${file}" ]] || fail "${label}: no nb bookmark file found for ${url}"
  printf '%s\n' "${file}"
}

dump_buku_records() {
  buku --nostdin --np -p -j </dev/null > "${TEST_ROOT}/buku.json" 2>/dev/null || true
}

buku_record_count() {
  dump_buku_records
  python3 - "${TEST_ROOT}/buku.json" <<'PY'
import json
import sys

raw = open(sys.argv[1], "r", encoding="utf-8").read().strip()
if not raw:
    print(0)
    raise SystemExit(0)
try:
    data = json.loads(raw)
except Exception:
    # An empty database prints "[ERROR] 0 records" or a creation notice.
    print(0)
    raise SystemExit(0)
print(len(data) if isinstance(data, list) else 0)
PY
}

assert_buku_record() {
  local url="$1"
  local title="$2"
  local tags="$3"
  local desc="$4"
  local label="$5"
  dump_buku_records
  python3 - "${TEST_ROOT}/buku.json" "${url}" "${title}" "${tags}" "${desc}" "${label}" <<'PY' || fail "${label}"
import json
import sys

path, url, exp_title, exp_tags, exp_desc, label = sys.argv[1:7]
with open(path, "r", encoding="utf-8") as handle:
    data = json.load(handle)
matches = [item for item in data if item.get("uri") == url]
if len(matches) != 1:
    print("FAIL %s: expected exactly 1 buku record for %s, got %d" % (label, url, len(matches)), file=sys.stderr)
    raise SystemExit(1)
record = matches[0]
checks = [
    ("title", record.get("title", ""), exp_title),
    ("tags", record.get("tags", ""), exp_tags),
    ("description", record.get("description", ""), exp_desc),
]
for name, actual, expected in checks:
    if actual != expected:
        print("FAIL %s: %s: expected %r, got %r" % (label, name, expected, actual), file=sys.stderr)
        raise SystemExit(1)
PY
}

assert_buku_has_url() {
  local url="$1"
  local label="$2"
  dump_buku_records
  python3 - "${TEST_ROOT}/buku.json" "${url}" "${label}" <<'PY' || fail "${label}"
import json
import sys

path, url, label = sys.argv[1:4]
with open(path, "r", encoding="utf-8") as handle:
    data = json.load(handle)
if not any(item.get("uri") == url for item in data):
    print("FAIL %s: URL not found in buku: %s" % (label, url), file=sys.stderr)
    raise SystemExit(1)
PY
}

run_expect_fail() {
  local label="$1"
  shift
  local out=""
  local rc=0
  out="$("$@" 2>&1)" || rc=$?
  if [[ "${rc}" -eq 0 ]]; then
    fail "${label}: expected nonzero exit status, got 0 (output: ${out})"
  fi
  printf '%s' "${out}"
}

# ---------------------------------------------------------------------------
section "Setup isolated nb and placeholder buku database"
# ---------------------------------------------------------------------------

nb init >/dev/null 2>&1
nb notebooks add Bookmarks >/dev/null 2>&1
nb notebooks add Notes >/dev/null 2>&1
nb plugins install "${PLUGIN}" >/dev/null 2>&1
[[ -f "${NB_DIR}/.plugins/buku.nb-plugin" ]] || fail "plugin was not installed into NB_DIR/.plugins"
pass "installed plugin into isolated NB_DIR"

# Placeholder buku records (all offline; network is never used).
buku --nostdin --np --tacit --offline \
  -a 'https://example.com/alpha' \
  --title 'Alpha & "Quotes" | pipe' \
  --tag 'alpha,beta' \
  --comment $'First line\nSecond line with <tag>' >/dev/null 2>&1
buku --nostdin --np --tacit --offline \
  -a 'https://example.com/unicode?x=1&y=2' \
  --title 'Ünïcode — 日本語' \
  --tag 'with space,gamma' >/dev/null 2>&1
buku --nostdin --np --tacit --offline \
  -a 'https://example.com/notags' \
  --title 'No Tags Record' >/dev/null 2>&1
buku --nostdin --np --tacit --offline \
  -a 'https://example.com/no-title' >/dev/null 2>&1

assert_eq "4" "$(buku_record_count)" "placeholder buku record count"
pass "created placeholder buku database with 4 records"

# ---------------------------------------------------------------------------
section "Help and plugin registration"
# ---------------------------------------------------------------------------

help_out="$(nb help buku 2>&1)"
assert_contains "${help_out}" "nb buku import" "nb help buku"
assert_contains "${help_out}" "buku -k" "nb help buku locked note"
pass "nb help buku shows plugin usage"

help_out2="$(nb buku help 2>&1)"
assert_contains "${help_out2}" "nb buku export" "nb buku help"
pass "nb buku help works"

usage_out="$(nb buku 2>&1)"
assert_contains "${usage_out}" "nb buku sync" "nb buku without args"
pass "nb buku without args prints usage"

bad_out="$(run_expect_fail "unknown subcommand" nb buku nope)"
assert_contains "${bad_out}" "unknown subcommand" "unknown subcommand error"
pass "unknown subcommand fails cleanly"

# ---------------------------------------------------------------------------
section "Import (buku -> nb)"
# ---------------------------------------------------------------------------

out="$(nb buku import --dry-run 2>&1)"
assert_contains "${out}" "Dry run: would add 4 bookmark(s) to nb:" "import dry-run preview"
assert_contains "${out}" "Import (buku -> nb) [dry run]: would add 4 to Bookmarks:, 0 already in nb, 0 failed" "import dry-run summary"
assert_eq "0" "$(nb_bookmark_count "${NB_DIR}/Bookmarks")" "import dry-run must not write nb files"
pass "import --dry-run is read-only"

out="$(nb buku import 2>&1)"
assert_contains "${out}" "Import (buku -> nb): 4 added to Bookmarks:, 0 already in nb, 0 failed" "import summary"
assert_eq "4" "$(nb_bookmark_count "${NB_DIR}/Bookmarks")" "nb bookmark count after import"
pass "import adds 4 bookmarks"

alpha_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/alpha" "import alpha")"
assert_file_contains "${alpha_file}" '# Alpha & "Quotes" | pipe (example.com)' "import alpha title"
assert_file_contains "${alpha_file}" '## Comment' "import alpha comment heading"
assert_file_contains "${alpha_file}" 'First line' "import alpha comment line 1"
assert_file_contains "${alpha_file}" 'Second line with <tag>' "import alpha comment line 2"
assert_file_contains "${alpha_file}" '#alpha #beta' "import alpha tags"
assert_file_not_contains "${alpha_file}" '## Source' "import should not save page source"
pass "import preserves title, multiline comment and tags"

unicode_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/unicode?x=1&y=2" "import unicode")"
assert_file_contains "${unicode_file}" '# Ünïcode — 日本語 (example.com)' "import unicode title"
assert_file_contains "${unicode_file}" '#gamma #with-space' "import tag normalization"
pass "import handles unicode titles and tag normalization"

notags_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/notags" "import no-tags")"
assert_file_not_contains "${notags_file}" '## Tags' "import no tags"
notitle_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/no-title" "import no-title")"
# nb generates a domain-only title when the source title is empty.
assert_file_contains "${notitle_file}" '# (example.com)' "import no-title nb fallback title"
pass "import handles empty tags and empty title"

out="$(nb buku import 2>&1)"
assert_contains "${out}" "Import (buku -> nb): 0 added to Bookmarks:, 4 already in nb, 0 failed" "idempotent import"
assert_eq "4" "$(nb_bookmark_count "${NB_DIR}/Bookmarks")" "nb bookmark count after second import"
assert_eq "4" "$(buku_record_count)" "buku record count unchanged by import"
pass "import is idempotent"

# ---------------------------------------------------------------------------
section "Export (nb -> buku)"
# ---------------------------------------------------------------------------

out="$(nb buku export --dry-run 2>&1)"
assert_contains "${out}" "Export (nb -> buku) [dry run]: would add 0, 4 already in buku, 0 failed" "export dry-run all existing"
assert_eq "4" "$(buku_record_count)" "buku count unchanged by export dry-run"
pass "export --dry-run does not write"

nb bookmark --no-request --skip-folder-prompt \
  --title 'Note Comment' --tags 'delta,epsilon' --comment 'A comment from nb' \
  'https://example.com/note-comment' 'Bookmarks:sub/' >/dev/null 2>&1
nb bookmark --no-request --skip-folder-prompt \
  --title 'Note Description' --tags 'zeta' --comment 'Fallback comment text' \
  'https://example.com/note-description' 'Bookmarks:' >/dev/null 2>&1
# Turn the second record's Comment section into Description to test fallback.
desc_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/note-description" "export description fixture")"
sed -i 's/^## Comment$/## Description/' "${desc_file}"
# Duplicate URL in a different folder, plus a fake encrypted bookmark file.
nb bookmark --no-request --skip-folder-prompt \
  --title 'Note Comment' --tags 'delta,epsilon' --comment 'A comment from nb' \
  'https://example.com/note-comment' 'Bookmarks:dup/' >/dev/null 2>&1
printf 'not a real encrypted bookmark\n' > "${NB_DIR}/Bookmarks/encrypted.bookmark.md.enc"

out="$(nb buku export --dry-run --verbose 2>&1)"
assert_contains "${out}" "Dry run: would add 2 bookmark(s) to buku:" "export dry-run preview count"
assert_contains "${out}" "Note Comment : https://example.com/note-comment" "export dry-run preview comment"
assert_contains "${out}" "Note Description : https://example.com/note-description" "export dry-run preview description"
assert_contains "${out}" "Export (nb -> buku) [dry run]: would add 2, 4 already in buku, 0 failed (7 scanned, 1 duplicate in nb, 1 encrypted skipped)" "export dry-run summary"
assert_eq "4" "$(buku_record_count)" "buku count unchanged by export dry-run preview"
pass "export dry-run previews additions and reports skipped files"

out="$(nb buku export 2>&1)"
assert_contains "${out}" "Export (nb -> buku): 2 added, 4 already in buku, 0 failed (7 scanned, 1 duplicate in nb, 1 encrypted skipped)" "export summary"
assert_eq "6" "$(buku_record_count)" "buku count after export"
pass "export adds new nb bookmarks to buku"

assert_buku_record 'https://example.com/note-comment' 'Note Comment' 'delta,epsilon' 'A comment from nb' "export comment mapping"
assert_buku_record 'https://example.com/note-description' 'Note Description' 'zeta' 'Fallback comment text' "export description fallback"
pass "export maps Comment, falls back to Description, and strips nb host suffix"

out="$(nb buku export 2>&1)"
assert_contains "${out}" "Export (nb -> buku): 0 added, 6 already in buku, 0 failed" "export idempotent"
assert_eq "6" "$(buku_record_count)" "buku count after second export"
pass "export is idempotent"

# ---------------------------------------------------------------------------
section "Sync (add-only union)"
# ---------------------------------------------------------------------------

buku --nostdin --np --tacit --offline \
  -a 'https://example.com/buku-sync' \
  --title 'Buku Sync' --tag 'buku-sync' --comment 'from buku' >/dev/null 2>&1
nb bookmark --no-request --skip-folder-prompt \
  --title 'Nb Sync' --tags 'nb-sync' --comment 'from nb' \
  'https://example.com/nb-sync' 'Bookmarks:' >/dev/null 2>&1

out="$(nb buku sync --dry-run 2>&1)"
assert_contains "${out}" "Import (buku -> nb) [dry run]: would add 1 to Bookmarks:, 6 already in nb, 0 failed" "sync dry-run import"
assert_contains "${out}" "Export (nb -> buku) [dry run]: would add 1, 6 already in buku, 0 failed (8 scanned, 1 duplicate in nb, 1 encrypted skipped)" "sync dry-run export"
assert_eq "7" "$(buku_record_count)" "buku count unchanged by sync dry-run"
pass "sync --dry-run previews both directions without writing"

out="$(nb buku sync 2>&1)"
assert_contains "${out}" "Import (buku -> nb): 1 added to Bookmarks:, 6 already in nb, 0 failed" "sync import"
assert_contains "${out}" "Export (nb -> buku): 1 added, 7 already in buku, 0 failed" "sync export"
assert_eq "8" "$(buku_record_count)" "buku count after sync"
sync_nb_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/buku-sync" "sync buku->nb")"
assert_file_contains "${sync_nb_file}" '# Buku Sync (example.com)' "sync title from buku"
assert_buku_record 'https://example.com/nb-sync' 'Nb Sync' 'nb-sync' 'from nb' "sync nb->buku"
pass "sync adds missing records in both directions"

out="$(nb buku sync 2>&1)"
assert_contains "${out}" "Import (buku -> nb): 0 added to Bookmarks:, 8 already in nb, 0 failed" "sync idempotent import"
assert_contains "${out}" "Export (nb -> buku): 0 added, 8 already in buku, 0 failed" "sync idempotent export"
assert_eq "8" "$(buku_record_count)" "buku count after second sync"
pass "sync is idempotent"

# ---------------------------------------------------------------------------
section "Add (dual-save)"
# ---------------------------------------------------------------------------

out="$(nb buku add 'https://example.com/add-new' --offline --title 'Add New' --tags 'eta,theta' --comment 'hello add' 2>&1)"
assert_contains "${out}" "Add: buku added, nb(Bookmarks) added: https://example.com/add-new" "add new summary"
assert_eq "9" "$(buku_record_count)" "buku count after add new"
assert_buku_record 'https://example.com/add-new' 'Add New' 'eta,theta' 'hello add' "add new buku record"
add_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/add-new" "add new nb")"
assert_file_contains "${add_file}" '# Add New (example.com)' "add new nb title"
assert_file_contains "${add_file}" '## Comment' "add new nb comment"
assert_file_contains "${add_file}" 'hello add' "add new nb comment body"
assert_file_contains "${add_file}" '#eta #theta' "add new nb tags"
pass "add creates records in buku and nb"

nb_count_before="$(nb_bookmark_count "${NB_DIR}/Bookmarks")"
out="$(nb buku add 'https://example.com/add-new' --offline 2>&1)"
assert_contains "${out}" "Already present in buku and nb(Bookmarks): https://example.com/add-new" "add existing"
assert_eq "9" "$(buku_record_count)" "buku count after adding existing"
assert_eq "${nb_count_before}" "$(nb_bookmark_count "${NB_DIR}/Bookmarks")" "nb count after adding existing"
pass "add is idempotent"

buku --nostdin --np --tacit --offline \
  -a 'https://example.com/add-mirror' \
  --title 'Mirror Me' --tag 'mirror-tag' --comment 'mirror desc' >/dev/null 2>&1
out="$(nb buku add 'https://example.com/add-mirror' --offline 2>&1)"
assert_contains "${out}" "Add: buku present, nb(Bookmarks) added: https://example.com/add-mirror" "add mirror summary"
assert_eq "10" "$(buku_record_count)" "buku count after add mirror"
mirror_file="$(require_nb_file "${NB_DIR}/Bookmarks" "https://example.com/add-mirror" "add mirror nb")"
assert_file_contains "${mirror_file}" '# Mirror Me (example.com)' "add mirror uses existing title"
assert_file_contains "${mirror_file}" 'mirror desc' "add mirror uses existing description"
assert_file_contains "${mirror_file}" '#mirror-tag' "add mirror uses existing tags"
pass "add mirrors an existing buku record into nb without modifying buku"

out="$(nb buku add 'https://example.com/add-dry' --offline --dry-run --title 'Dry' 2>&1)"
assert_contains "${out}" "[dry-run] would add to buku: https://example.com/add-dry" "add dry-run buku"
assert_contains "${out}" "[dry-run] would add to nb Bookmarks: https://example.com/add-dry" "add dry-run nb"
assert_eq "10" "$(buku_record_count)" "buku count unchanged by add dry-run"
[[ -z "$(nb_file_for_url "${NB_DIR}/Bookmarks" "https://example.com/add-dry")" ]] || fail "add --dry-run wrote an nb file"
pass "add --dry-run writes nothing"

out="$(nb buku add 'https://example.com/add-folder' --offline --to 'Bookmarks:added/inside/' --title 'Add Folder' 2>&1)"
assert_contains "${out}" "Add: buku added, nb(Bookmarks:added/inside/) added: https://example.com/add-folder" "add folder summary"
folder_file="$(require_nb_file "${NB_DIR}/Bookmarks/added/inside" "https://example.com/add-folder" "add folder nb")"
[[ "${folder_file}" == *"/Bookmarks/added/inside/"* ]] || fail "add --to folder put bookmark in wrong path: ${folder_file}"
pass "add --to creates the target folder"

# ---------------------------------------------------------------------------
section "Folder, notebook, selector and --all handling"
# ---------------------------------------------------------------------------

buku --nostdin --np --tacit --offline \
  -a 'https://example.com/folder-import' --title 'Folder Import' --tag 'folder' >/dev/null 2>&1
out="$(nb buku import --to 'Bookmarks:imports/sub/' 2>&1)"
assert_contains "${out}" "Import (buku -> nb): 1 added to Bookmarks:imports/sub/, 11 already in nb, 0 failed" "import folder summary"
folder_import_file="$(require_nb_file "${NB_DIR}/Bookmarks/imports/sub" "https://example.com/folder-import" "import folder nb")"
[[ "${folder_import_file}" == *"/Bookmarks/imports/sub/"* ]] || fail "import --to folder put bookmark in wrong path: ${folder_import_file}"
pass "import --to creates nested folders"

buku --nostdin --np --tacit --offline \
  -a 'https://example.com/newbook-import' --title 'NewBook Import' --tag 'newbook' >/dev/null 2>&1
out="$(nb buku import --to 'FreshBook:' 2>&1)"
assert_contains "${out}" "Import (buku -> nb): 13 added to FreshBook:, 0 already in nb, 0 failed" "import missing notebook summary"
newbook_file="$(require_nb_file "${NB_DIR}/FreshBook" "https://example.com/newbook-import" "import missing notebook")"
assert_file_contains "${newbook_file}" '# NewBook Import (example.com)' "import missing notebook title"
pass "import creates a missing target notebook"

buku --nostdin --np --tacit --offline \
  -a 'https://example.com/drybook-import' --title 'DryBook Import' >/dev/null 2>&1
out="$(nb buku import --to 'DryBook:' --dry-run 2>&1)"
assert_contains "${out}" "Import (buku -> nb) [dry run]: would add" "import dry-run missing notebook"
[[ ! -d "${NB_DIR}/DryBook" ]] || fail "import --dry-run created missing notebook DryBook"
pass "import --dry-run does not create a missing notebook"

bad_selector="$(run_expect_fail "invalid folder selector" nb buku import --to 'Bookmarks:../escape/' --dry-run)"
assert_contains "${bad_selector}" "invalid folder path" "invalid folder selector error"
pass "selector validation rejects parent-directory traversal"

nb bookmark --no-request --skip-folder-prompt \
  --title 'Notes Only' --tags 'notes' \
  'https://example.com/notes-only' 'Notes:' >/dev/null 2>&1
out="$(nb buku export --all 2>&1)"
assert_contains "${out}" "Export (nb -> buku): 1 added" "export --all summary"
assert_buku_has_url 'https://example.com/notes-only' "export --all adds Notes bookmark"
pass "export --all scans all unarchived global notebooks"

# ---------------------------------------------------------------------------
section "Search"
# ---------------------------------------------------------------------------

out="$(nb buku search alpha 2>&1)"
assert_contains "${out}" "Alpha & \"Quotes\" | pipe" "search finds title"
assert_contains "${out}" "https://example.com/alpha" "search finds URL"
pass "search passes query to buku"

out="$(run_expect_fail "search without query" nb buku search)"
assert_contains "${out}" "search requires a query" "search usage error"
pass "search without query fails cleanly"

# ---------------------------------------------------------------------------
section "Error handling"
# ---------------------------------------------------------------------------

missing_rc=0
missing_out="$(NB_BUKU_BUKU_BIN='definitely-not-a-buku-binary' nb buku import --dry-run 2>&1)" || missing_rc=$?
[[ "${missing_rc}" -ne 0 ]] || fail "missing buku binary: expected nonzero exit status"
assert_contains "${missing_out}" "buku not found" "missing buku binary error"
pass "missing buku binary gives a clear error"

# Lock the placeholder database (password is only used in this isolated dir).
printf 'secret\nsecret\n' | buku --nostdin --lock 4 >/dev/null 2>&1
[[ -f "${XDG_DATA_HOME}/buku/bookmarks.db.enc" ]] || fail "failed to lock placeholder buku database"
[[ ! -f "${XDG_DATA_HOME}/buku/bookmarks.db" ]] || fail "plaintext placeholder database still exists after lock"

for subcommand in import export sync; do
  locked_out="$(run_expect_fail "locked database (${subcommand})" nb buku "${subcommand}")"
  assert_contains "${locked_out}" "the buku database is locked" "locked message (${subcommand})"
  assert_contains "${locked_out}" "buku -k" "locked hint (${subcommand})"
done
locked_search="$(run_expect_fail "locked database (search)" nb buku search alpha)"
assert_contains "${locked_search}" "the buku database is locked" "locked message (search)"

printf 'secret\n' | buku --nostdin --unlock 4 >/dev/null 2>&1
[[ -f "${XDG_DATA_HOME}/buku/bookmarks.db" ]] || fail "failed to unlock placeholder buku database"
pass "locked database is detected with a clear message (import/export/sync/search)"

# ---------------------------------------------------------------------------
section "Summary"
# ---------------------------------------------------------------------------

printf '\nAll tests passed (%d checks).\n' "${PASS_COUNT}"
