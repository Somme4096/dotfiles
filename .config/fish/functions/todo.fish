#!/usr/bin/env fish
# Single-file todo.txt manager with interactive capture UI, nb-style
# subcommands, and an nb-style web interface.
#
# Config: ~/.config/todo/config.fish (or $XDG_CONFIG_HOME/todo/config.fish)
#
# Example ~/.config/todo/config.fish:
#   set -q TODO_FILE; or set -gx TODO_FILE "$HOME/todo.txt"
#   set -q TODO_AUTO_DATE; or set -gx TODO_AUTO_DATE 0
#   set -q TODO_DATE_POSITION; or set -gx TODO_DATE_POSITION prepend
#   set -q TODO_ARCHIVE_ON_DONE; or set -gx TODO_ARCHIVE_ON_DONE 0
#   set -q TODO_LATEST_COUNT; or set -gx TODO_LATEST_COUNT 5
#   set -q TODO_WEB_HOST; or set -gx TODO_WEB_HOST 127.0.0.1
#   set -q TODO_WEB_PORT; or set -gx TODO_WEB_PORT 6789
#   set -q TODO_WEB_LIMIT; or set -gx TODO_WEB_LIMIT 30
#   set -q TODO_COLOR_PRIMARY; or set -gx TODO_COLOR_PRIMARY "#4385BE"

function todo --description "Manage todo.txt with interactive UI, nb-style commands, and web browse"
    set -l __version "0.1.0"

    # --- config loading ----------------------------------------------------

    set -l xdg_config "$XDG_CONFIG_HOME"
    if test -z "$xdg_config"
        set xdg_config "$HOME/.config"
    end
    set -g __todo_config_file "$xdg_config/todo/config.fish"
    set -g __todo_version "$__version"

    # Source user config directly in todo's scope so `set`, `set -g`, and
    # `set -gx` all work.
    if test -f "$__todo_config_file"
        source "$__todo_config_file"
    end

    # Resolve settings into __todo_* globals so helpers never depend on
    # caller scoping. Prefer ./todo.txt in the current directory if present.
    if test -f "$PWD/todo.txt"
        set -g __todo_file "$PWD/todo.txt"
        set -g __todo_done_file "$PWD/done.txt"
    else
        set -l raw_file "$HOME/todo.txt"
        if set -q TODO_FILE; and test -n "$TODO_FILE"
            set raw_file "$TODO_FILE"
        else if set -q TODO_DIR; and test -n "$TODO_DIR"
            set raw_file "$TODO_DIR/todo.txt"
        end
        set -g __todo_file (string replace -r '^~(?=/|$)' "$HOME" -- "$raw_file")

        set -l todo_dir (command dirname -- "$__todo_file")
        set -l raw_done "$todo_dir/done.txt"
        if set -q TODO_DONE_FILE; and test -n "$TODO_DONE_FILE"
            set raw_done "$TODO_DONE_FILE"
        end
        set -g __todo_done_file (string replace -r '^~(?=/|$)' "$HOME" -- "$raw_done")
    end

    set -g __todo_auto_date 0
    if set -q TODO_AUTO_DATE; and test "$TODO_AUTO_DATE" = 1
        set -g __todo_auto_date 1
    end

    set -g __todo_date_position "prepend"
    if set -q TODO_DATE_POSITION
        set -l _pos (string lower -- "$TODO_DATE_POSITION")
        if test "$_pos" = append; or test "$_pos" = prepend
            set -g __todo_date_position "$_pos"
        end
    end

    set -g __todo_archive_on_done 0
    if set -q TODO_ARCHIVE_ON_DONE; and test "$TODO_ARCHIVE_ON_DONE" = 1
        set -g __todo_archive_on_done 1
    end

    set -g __todo_latest_count 5
    if set -q TODO_LATEST_COUNT; and string match -qr '^[1-9][0-9]*$' -- "$TODO_LATEST_COUNT"
        set -g __todo_latest_count "$TODO_LATEST_COUNT"
    end

    set -g __todo_web_host "127.0.0.1"
    if set -q TODO_WEB_HOST; and test -n "$TODO_WEB_HOST"
        set -g __todo_web_host "$TODO_WEB_HOST"
    end

    set -g __todo_web_port "6789"
    if set -q TODO_WEB_PORT; and string match -qr '^[0-9]+$' -- "$TODO_WEB_PORT"
        set -g __todo_web_port "$TODO_WEB_PORT"
    end

    set -g __todo_web_limit "30"
    if set -q TODO_WEB_LIMIT; and string match -qr '^[1-9][0-9]*$' -- "$TODO_WEB_LIMIT"
        set -g __todo_web_limit "$TODO_WEB_LIMIT"
    end

    set -g __todo_color_primary "#4385BE"
    if set -q TODO_COLOR_PRIMARY; and string match -qr '^#[0-9a-fA-F]{3,6}$' -- "$TODO_COLOR_PRIMARY"
        set -g __todo_color_primary "$TODO_COLOR_PRIMARY"
    end

    set -g __todo_no_color 0
    if set -q NO_COLOR; and test -n "$NO_COLOR"
        set -g __todo_no_color 1
    else if set -q TODO_NO_COLOR; and test "$TODO_NO_COLOR" = 1
        set -g __todo_no_color 1
    end

    set -g __todo_editor ""
    if set -q TODO_EDITOR; and test -n "$TODO_EDITOR"
        set -g __todo_editor "$TODO_EDITOR"
    else if set -q VISUAL; and test -n "$VISUAL"
        set -g __todo_editor "$VISUAL"
    else if set -q EDITOR; and test -n "$EDITOR"
        set -g __todo_editor "$EDITOR"
    else if command -sq vim
        set -g __todo_editor vim
    else if command -sq nano
        set -g __todo_editor nano
    else if command -sq vi
        set -g __todo_editor vi
    end

    # --- helpers -----------------------------------------------------------

    function __todo_ensure_file
        set -l dir (command dirname -- "$__todo_file")
        if not test -d "$dir"
            command mkdir -p -- "$dir"
        end
        if not test -f "$__todo_file"
            command touch -- "$__todo_file"
        end
    end

    function __todo_use_color
        set -l target stdout
        if set -q argv[1]
            set target "$argv[1]"
        end
        if test "$__todo_no_color" = 1; or test "$TERM" = dumb
            return 1
        end
        if test "$target" = tty
            test -w /dev/tty
        else
            isatty stdout
        end
    end

    function __todo_style_line
        set -l line (string replace -r '^[-*]\s+' '' -- "$argv[1]")
        set -l enabled 0
        if set -q argv[2]
            set enabled "$argv[2]"
        else if __todo_use_color stdout
            set enabled 1
        end
        if test "$enabled" != 1
            printf '%s' "$line"
            return 0
        end

        set -l reset (printf '\033[0m')
        set -l dim (printf '\033[2m')
        set -l bold (printf '\033[1m')
        set -l strike (printf '\033[2;9m')
        set -l pri_a (printf '\033[1;31m')
        set -l pri_b (printf '\033[1;33m')
        set -l pri_c (printf '\033[1;34m')
        set -l pri_other (printf '\033[1m')
        set -l kw_note (printf '\033[1;94m')
        set -l c_proj (printf '\033[34m')
        set -l c_ctx (printf '\033[36m')
        set -l c_tag (printf '\033[35m')
        set -l c_meta (printf '\033[33m')

        set -l prefix ""
        set -l rest (string replace -r '^[-*]\s+' '' -- "$line")

        if string match -qr '^x(\s|$)' -- "$rest"
            printf '%s%s%s' "$strike" "$rest" "$reset"
            return 0
        end

        # Note mode: "!" prefix (only visible while typing in input box)
        if string match -qr '^!\s*' -- "$rest"
            set prefix "$kw_note!$reset"
            set rest (string replace -r '^!' '' -- "$rest")
            if string match -qr '^\s+' -- "$rest"
                set -l sp (string match -r '^\s+' -- "$rest")
                set prefix "$prefix$sp"
                set rest (string replace -r '^\s+' '' -- "$rest")
            end
        end

        if string match -qr '^\([A-Z]\)(\s|$)' -- "$rest"
            set -l p (string sub -s 2 -l 1 -- "$rest")
            set -l ptok (string match -r '^\([A-Z]\)' -- "$rest")
            set -l pcol "$pri_other"
            switch "$p"
                case A
                    set pcol "$pri_a"
                case B
                    set pcol "$pri_b"
                case C
                    set pcol "$pri_c"
            end
            set prefix "$pcol$ptok$reset"
            set rest (string replace -r '^\([A-Z]\)' '' -- "$rest")
            if string match -qr '^\s+' -- "$rest"
                set -l sp (string match -r '^\s+' -- "$rest")
                set prefix "$prefix$sp"
                set rest (string replace -r '^\s+' '' -- "$rest")
            end
        end

        if string match -qr '^[0-9]{4}-[0-9]{2}-[0-9]{2}(\s|$)' -- "$rest"
            set -l dtok (string match -r '^[0-9]{4}-[0-9]{2}-[0-9]{2}' -- "$rest")
            set prefix "$prefix$dim$dtok$reset"
            set rest (string replace -r '^[0-9]{4}-[0-9]{2}-[0-9]{2}' '' -- "$rest")
            if string match -qr '^\s+' -- "$rest"
                set -l sp (string match -r '^\s+' -- "$rest")
                set prefix "$prefix$sp"
                set rest (string replace -r '^\s+' '' -- "$rest")
            end
        end

        set -l out ""
        set -l first 1
        for tok in (string split ' ' -- "$rest")
            if test "$first" = 0
                set out "$out "
            end
            set first 0
            if string match -qr '^\+\S+$' -- "$tok"
                set out "$out$c_proj$tok$reset"
            else if string match -qr '^@\S+$' -- "$tok"
                set out "$out$c_ctx$tok$reset"
            else if string match -qr '^#\S+$' -- "$tok"
                set out "$out$c_tag$tok$reset"
            else if string match -qr '^[A-Za-z][A-Za-z0-9_-]*:\S+$' -- "$tok"; and not string match -qr '^https?://' -- "$tok"
                set out "$out$c_meta$tok$reset"
            else
                set out "$out$tok"
            end
        end
        printf '%s%s' "$prefix" "$out"
    end

    function __todo_counts
        if not test -f "$__todo_file"
            echo "0 0 0"
            return 0
        end
        command awk '
            /^[[:space:]]*$/ { next }
            /^[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]*$/ { next }
            {
                s = $0
                sub(/^[-*][[:space:]]+/, "", s)
                if (s ~ /^x([[:space:]]|$)/) { done++; next }
                open++
            }
            END { printf "%d %d %d\n", open+0, done+0, open+done+0 }
        ' "$__todo_file"
    end

    function __todo_get_line
        set -l id "$argv[1]"
        if not string match -qr '^[1-9][0-9]*$' -- "$id"
            return 1
        end
        if not test -f "$__todo_file"
            return 1
        end
        set -l found (command awk -v target="$id" 'NR == target { print; ok=1; exit } END { exit (ok ? 0 : 1) }' "$__todo_file")
        set -l rc $status
        set -l found_trimmed (string trim -- "$found")
        if test "$rc" -ne 0; or test -z "$found_trimmed"
            return 1
        end
        printf '%s\n' "$found"
    end

    # Shared natural-language date parser & replacer (reused by CLI add and TUI)
    set -g __todo_nldate_py '
import calendar, datetime, re

_NL_WEEKDAYS = {
    "monday": 0, "mon": 0,
    "tuesday": 1, "tue": 1, "tues": 1,
    "wednesday": 2, "wed": 2,
    "thursday": 3, "thu": 3, "thur": 3, "thurs": 3,
    "friday": 4, "fri": 4,
    "saturday": 5, "sat": 5,
    "sunday": 6, "sun": 6,
}
_NL_MONTHS = {
    "jan": 1, "january": 1,
    "feb": 2, "february": 2,
    "mar": 3, "march": 3,
    "apr": 4, "april": 4,
    "may": 5,
    "jun": 6, "june": 6,
    "jul": 7, "july": 7,
    "aug": 8, "august": 8,
    "sep": 9, "sept": 9, "september": 9,
    "oct": 10, "october": 10,
    "nov": 11, "november": 11,
    "dec": 12, "december": 12,
}
_NL_MONTH_ALT = r"(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
_NL_FULL_WD_ALT = r"(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)"
_NL_SHORT_WD_ALT = r"(?:mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)"

def _nl_add_months(d, n):
    m = d.month - 1 + n
    y = d.year + m // 12
    m = m % 12 + 1
    day = min(d.day, calendar.monthrange(y, m)[1])
    return datetime.date(y, m, day)

def _nl_next_weekday(today, target_wd):
    delta = (target_wd - today.weekday()) % 7
    if delta == 0:
        delta = 7
    return today + datetime.timedelta(days=delta)

def _nl_resolve_month_day(today, mon_str, day_str, year_str=None):
    mon = _NL_MONTHS[mon_str.lower()]
    day = int(day_str)
    if year_str:
        return datetime.date(int(year_str), mon, day)
    cand = datetime.date(today.year, mon, day)
    if cand < today:
        cand = datetime.date(today.year + 1, mon, day)
    return cand

def parse_nl_date(raw, today=None):
    if today is None:
        today = datetime.date.today()
    s = raw.strip().lower()
    if not s:
        return None
    if s in ("today", "tod", "tonight"):
        return today.isoformat()
    if s in ("tomorrow", "tom", "tmrw"):
        return (today + datetime.timedelta(days=1)).isoformat()
    if s == "yesterday":
        return (today - datetime.timedelta(days=1)).isoformat()
    if s == "next week":
        return (today + datetime.timedelta(days=7)).isoformat()
    if s == "next month":
        return _nl_add_months(today, 1).isoformat()
    mw = re.match(r"^\+(\d+)w$", s)
    if mw:
        return (today + datetime.timedelta(weeks=int(mw.group(1)))).isoformat()
    md = re.match(r"^\+(\d+)d?$", s)
    if md:
        return (today + datetime.timedelta(days=int(md.group(1)))).isoformat()
    mi = re.match(r"^in\s+(\d+)\s*(days?|weeks?|months?)$", s)
    if mi:
        n = int(mi.group(1))
        unit = mi.group(2)
        if unit.startswith("day"):
            return (today + datetime.timedelta(days=n)).isoformat()
        if unit.startswith("week"):
            return (today + datetime.timedelta(weeks=n)).isoformat()
        if unit.startswith("month"):
            return _nl_add_months(today, n).isoformat()
    mwd = re.match(r"^(?:(?:next|this|on|by)\s+)?(" + _NL_FULL_WD_ALT + r"|" + _NL_SHORT_WD_ALT + r")$", s)
    if mwd:
        return _nl_next_weekday(today, _NL_WEEKDAYS[mwd.group(1)]).isoformat()
    mmd = re.match(r"^(" + _NL_MONTH_ALT + r")\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?$", s)
    if mmd:
        try:
            return _nl_resolve_month_day(today, mmd.group(1), mmd.group(2), mmd.group(3)).isoformat()
        except ValueError:
            return None
    mdm = re.match(r"^(\d{1,2})(?:st|nd|rd|th)?\s+(" + _NL_MONTH_ALT + r")(?:,?\s+(\d{4}))?$", s)
    if mdm:
        try:
            return _nl_resolve_month_day(today, mdm.group(2), mdm.group(1), mdm.group(3)).isoformat()
        except ValueError:
            return None
    if re.match(r"^\d{4}-\d{2}-\d{2}$", s):
        try:
            datetime.date.fromisoformat(s)
            return s
        except ValueError:
            return None
    return None

_NL_RULES = [
    (re.compile(r"(?<![+@#A-Za-z0-9_:/-])(?:(?:by|due|on)\s+)?(in\s+\d+\s*(?:days?|weeks?|months?))(?![A-Za-z0-9_-])", re.I), 1),
    (re.compile(r"(?<![+@#A-Za-z0-9_:/-])(?:(?:by|due|on)\s+)?(next\s+week|next\s+month)(?![A-Za-z0-9_-])", re.I), 1),
    (re.compile(r"(?<![+@#A-Za-z0-9_:/-])(?:(?:by|due|on)\s+)?(?:(?:next|this)\s+)?(" + _NL_FULL_WD_ALT + r")(?![A-Za-z0-9_-])", re.I), 1),
    (re.compile(r"(?<![+@#A-Za-z0-9_:/-])(?:by|due|on|this|next)\s+(" + _NL_SHORT_WD_ALT + r")(?![A-Za-z0-9_-])", re.I), 1),
    (re.compile(r"(?<![+@#A-Za-z0-9_:/-])(?:(?:by|due|on)\s+)?(" + _NL_MONTH_ALT + r"\s+\d{1,2}(?:st|nd|rd|th)?(?:,?\s+\d{4})?)(?![A-Za-z0-9_-])", re.I), 1),
    (re.compile(r"(?<![+@#A-Za-z0-9_:/-])(?:(?:by|due|on)\s+)?(\d{1,2}(?:st|nd|rd|th)?\s+" + _NL_MONTH_ALT + r"(?:,?\s+\d{4})?)(?![A-Za-z0-9_-])", re.I), 1),
    (re.compile(r"(?<![+@#A-Za-z0-9_:/-])(?:(?:by|due|on)\s+)?(today|tod|tonight|tomorrow|tom|tmrw|yesterday)(?![A-Za-z0-9_-])", re.I), 1),
]

def replace_nl_dates(text, today=None):
    if today is None:
        today = datetime.date.today()
    # 1. Replace due:<natural-expr> first
    def _due_sub(m):
        val = m.group(2)
        if re.match(r"^\d{4}-\d{2}-\d{2}$", val):
            return m.group(0)
        resolved = parse_nl_date(val, today=today)
        return (m.group(1) + "due:" + resolved) if resolved else m.group(0)
    out = re.sub(r"(^|\s)due:([^\s]+)", _due_sub, text)
    # 2. If a concrete due:YYYY-MM-DD already exists, leave prose alone
    if re.search(r"(?:^|\s)due:\d{4}-\d{2}-\d{2}(?:\s|$)", out):
        return out
    # 3. Replace the first standalone natural-language date phrase
    for rx, grp in _NL_RULES:
        m = rx.search(out)
        if not m:
            continue
        expr = m.group(grp)
        # Skip matches that fall inside a URL token
        tok_start = out.rfind(" ", 0, m.start()) + 1
        tok_end = out.find(" ", m.end())
        if tok_end == -1:
            tok_end = len(out)
        tok = out[tok_start:tok_end]
        if tok.startswith(("http://", "https://", "+", "@", "#")):
            continue
        resolved = parse_nl_date(expr, today=today)
        if resolved:
            out = out[:m.start()] + "due:" + resolved + out[m.end():]
            out = re.sub(r"  +", " ", out).strip()
            break
    return out

DATE_HEADER_RE = re.compile(r"^\d{4}-\d{2}-\d{2}\s*$")
BULLET_RE = re.compile(r"^[-*]\s+")

def strip_bullet(text):
    return BULLET_RE.sub("", text, count=1)

def add_bullet(text):
    s = text.strip()
    if not s or DATE_HEADER_RE.match(s) or BULLET_RE.match(s):
        return s
    return "- " + s

def insert_task_with_date(lines, text, today_s=None, position="prepend"):
    if today_s is None:
        today_s = datetime.date.today().isoformat()
    if position not in ("prepend", "append"):
        position = "prepend"
    text = add_bullet(text)
    out = list(lines)
    hdr_idx = None
    for i, ln in enumerate(out):
        if ln.strip() == today_s:
            hdr_idx = i
            break
    if hdr_idx is not None:
        if position == "append":
            ins = hdr_idx + 1
            while ins < len(out):
                if not out[ins].strip() or DATE_HEADER_RE.match(out[ins]):
                    break
                ins += 1
            out.insert(ins, text)
            return out, ins + 1
        ins = hdr_idx + 1
        out.insert(ins, text)
        return out, ins + 1
    if not any(ln.strip() for ln in out):
        return [today_s, text], 2
    if position == "append":
        while out and not out[-1].strip():
            out.pop()
        out.extend(["", today_s, text])
        return out, len(out)
    while out and not out[0].strip():
        out.pop(0)
    out = [today_s, text, ""] + out
    return out, 2
'

    function __todo_normalize_dates
        set -l raw "$argv[1]"
        if not command -sq python3
            printf '%s\n' "$raw"
            return 0
        end
        set -l out (TODO_NL_TEXT="$raw" command python3 -c "$__todo_nldate_py
import os, sys
sys.stdout.write(replace_nl_dates(os.environ[\"TODO_NL_TEXT\"]))
")
        if test $status -eq 0; and test -n "$out"
            printf '%s\n' "$out"
        else
            printf '%s\n' "$raw"
        end
    end

    function __todo_append_line
        set -l text (string trim -- "$argv[1]")
        if test -z "$text"
            return 1
        end
        # Normalize embedded newlines to spaces to keep todo.txt one-task-per-line
        set text (string replace -ra '[\r\n]+' ' ' -- "$text")
        __todo_ensure_file

        if test "$__todo_auto_date" = 1; and not string match -qr '^x(\s|$)' -- "$text"
            set -l today (command date +%Y-%m-%d)
            if string match -qr '^\([A-Z]\)\s+[0-9]{4}-[0-9]{2}-[0-9]{2}(\s|$)' -- "$text"
                # already has priority + date
            else if string match -qr '^[0-9]{4}-[0-9]{2}-[0-9]{2}(\s|$)' -- "$text"
                # already has date
            else if string match -qr '^\([A-Z]\)\s+' -- "$text"
                set -l pri (string match -r '^\([A-Z]\)\s+' -- "$text")
                set -l rest (string replace -r '^\([A-Z]\)\s+' '' -- "$text")
                set text "$pri$today $rest"
            else
                set text "$today $text"
            end
        end

        if command -sq python3
            TODO_INS_FILE="$__todo_file" \
            TODO_INS_TEXT="$text" \
            TODO_INS_POS="$__todo_date_position" \
            command python3 -c "$__todo_nldate_py
import os, sys, tempfile
path = os.environ[\"TODO_INS_FILE\"]
text = os.environ[\"TODO_INS_TEXT\"]
pos = os.environ.get(\"TODO_INS_POS\", \"prepend\")
lines = []
if os.path.exists(path):
    with open(path, \"r\", encoding=\"utf-8\", errors=\"replace\") as f:
        lines = [ln.rstrip(\"\\r\\n\") for ln in f.readlines()]
new_lines, line_no = insert_task_with_date(lines, text, position=pos)
parent = os.path.dirname(os.path.abspath(path)) or \".\"
os.makedirs(parent, exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=\".todo.\", dir=parent)
with os.fdopen(fd, \"w\", encoding=\"utf-8\", newline=\"\\n\") as f:
    for ln in new_lines:
        f.write(ln + \"\\n\")
os.replace(tmp, path)
print(line_no)
"
            return $status
        end

        printf '%s\n' "$text" >> "$__todo_file"
        command awk 'END { print NR }' "$__todo_file"
    end

    function __todo_write_replaced
        set -l mode "$argv[1]"
        set -l id "$argv[2]"
        set -l new_text ""
        if test (count $argv) -ge 3
            set new_text "$argv[3]"
        end
        __todo_ensure_file
        set -l dir (command dirname -- "$__todo_file")
        set -l tmp (command mktemp "$dir/.todo.XXXXXX")
        if test -z "$tmp"
            echo "Failed to create temp file." >&2
            return 1
        end

        if test "$mode" = delete
            command awk -v target="$id" 'NR != target { print }' "$__todo_file" > "$tmp"
        else
            TODO_VAL="$new_text" command awk -v target="$id" 'NR == target { print ENVIRON["TODO_VAL"]; next } { print }' "$__todo_file" > "$tmp"
        end
        set -l rc $status
        if test "$rc" -ne 0
            command rm -f -- "$tmp"
            return 1
        end
        command mv -f -- "$tmp" "$__todo_file"
    end

    function __todo_mark_done
        set -l id "$argv[1]"
        set -l line (__todo_get_line "$id")
        if test $status -ne 0
            echo "Task [$id] not found." >&2
            return 1
        end
        set -l plain (string replace -r '^[-*]\s+' '' -- "$line")
        if string match -qr '^x(\s|$)' -- "$plain"
            echo "Task [$id] is already done."
            return 0
        end
        set -l body (string replace -r '^\([A-Z]\)\s+' '' -- "$plain")
        set -l today (command date +%Y-%m-%d)
        set -l done_line "- x $today $body"

        set -l _c 0
        __todo_use_color stdout; and set _c 1
        if test "$__todo_archive_on_done" = 1
            set -l done_dir (command dirname -- "$__todo_done_file")
            if not test -d "$done_dir"
                command mkdir -p -- "$done_dir"
            end
            printf '%s\n' "$done_line" >> "$__todo_done_file"
            __todo_write_replaced delete "$id"
            echo "Done & archived [$id]: "(__todo_style_line "$done_line" "$_c")
        else
            __todo_write_replaced replace "$id" "$done_line"
            echo "Done [$id]: "(__todo_style_line "$done_line" "$_c")
        end
    end

    function __todo_mark_undo
        set -l id "$argv[1]"
        set -l line (__todo_get_line "$id")
        if test $status -ne 0
            echo "Task [$id] not found." >&2
            return 1
        end
        set -l plain (string replace -r '^[-*]\s+' '' -- "$line")
        if not string match -qr '^x(\s|$)' -- "$plain"
            echo "Task [$id] is already open."
            return 0
        end
        set -l undone (string replace -r '^x\s+' '' -- "$plain")
        set undone (string replace -r '^[0-9]{4}-[0-9]{2}-[0-9]{2}\s+' '' -- "$undone")
        set undone "- $undone"
        __todo_write_replaced replace "$id" "$undone"
        set -l _c 0
        __todo_use_color stdout; and set _c 1
        echo "Reopened [$id]: "(__todo_style_line "$undone" "$_c")
    end

    function __todo_set_priority
        set -l id "$argv[1]"
        set -l pri (string upper -- "$argv[2]")
        set -l line (__todo_get_line "$id")
        if test $status -ne 0
            echo "Task [$id] not found." >&2
            return 1
        end
        set -l plain (string replace -r '^[-*]\s+' '' -- "$line")
        if string match -qr '^x(\s|$)' -- "$plain"
            echo "Cannot set priority on completed task [$id]." >&2
            return 1
        end
        set -l body (string replace -r '^\([A-Z]\)\s+' '' -- "$plain")
        set -l updated "$body"
        if test "$pri" = "-"; or test "$pri" = none; or test "$pri" = clear; or test -z "$pri"
            set updated "$body"
        else if string match -qr '^[A-Z]$' -- "$pri"
            set updated "($pri) $body"
        else
            echo "Priority must be A-Z or - to clear." >&2
            return 1
        end
        set updated "- $updated"
        __todo_write_replaced replace "$id" "$updated"
        set -l _c 0
        __todo_use_color stdout; and set _c 1
        echo "Updated [$id]: "(__todo_style_line "$updated" "$_c")
    end

    function __todo_archive
        if not test -f "$__todo_file"
            echo "No todo file at $__todo_file"
            return 0
        end
        set -l done_count (command awk '/^([-*][[:space:]]+)?x([[:space:]]|$)/ { c++ } END { print c+0 }' "$__todo_file")
        if test "$done_count" -eq 0
            echo "Nothing to archive."
            return 0
        end
        set -l done_dir (command dirname -- "$__todo_done_file")
        if not test -d "$done_dir"
            command mkdir -p -- "$done_dir"
        end
        set -l dir (command dirname -- "$__todo_file")
        set -l tmp (command mktemp "$dir/.todo.XXXXXX")
        command awk '/^([-*][[:space:]]+)?x([[:space:]]|$)/ { print }' "$__todo_file" >> "$__todo_done_file"
        command awk '!/^([-*][[:space:]]+)?x([[:space:]]|$)/ { print }' "$__todo_file" > "$tmp"
        command mv -f -- "$tmp" "$__todo_file"
        echo "Archived $done_count task(s) to $__todo_done_file"
    end

    function __todo_query_items
        # Args: filter(open|done|all) sort_mode(pri|id) reverse(0|1) pri_filter query...
        set -l filter "$argv[1]"
        set -l sort_mode "$argv[2]"
        set -l reverse "$argv[3]"
        set -l pri_filter "$argv[4]"
        set -l terms
        if test (count $argv) -ge 5
            set terms $argv[5..-1]
        end

        if not test -f "$__todo_file"
            return 0
        end

        set -l rows (command awk -v flt="$filter" -v sm="$sort_mode" -v pf="$pri_filter" '
            /^[[:space:]]*$/ { next }
            /^[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]*$/ { next }
            {
                raw_clean = $0
                sub(/^[-*][[:space:]]+/, "", raw_clean)
                is_done = (raw_clean ~ /^x([[:space:]]|$)/)
                if (flt == "open" && is_done) next
                if (flt == "done" && !is_done) next

                pri = ""
                if (!is_done && raw_clean ~ /^\([A-Z]\)[[:space:]]+/) {
                    pri = substr(raw_clean, 2, 1)
                }
                if (pf != "" && pri != pf) next

                if (sm == "id") {
                    key = sprintf("%06d", NR)
                } else if (is_done) {
                    key = "2_z"
                } else if (pri != "") {
                    key = "0_" pri
                } else {
                    key = "1_z"
                }
                printf "%s\t%d\t%s\n", key, NR, raw_clean
            }
        ' "$__todo_file")

        if test (count $rows) -eq 0
            return 0
        end

        set -l tab (printf '\t')
        set -l sorted
        if test "$reverse" = 1
            set sorted (printf '%s\n' $rows | command sort -t "$tab" -k1,1r -k2,2nr)
        else
            set sorted (printf '%s\n' $rows | command sort -t "$tab" -k1,1 -k2,2n)
        end

        for row in $sorted
            set -l parts (string split -m 2 "$tab" -- "$row")
            set -l id "$parts[2]"
            set -l text "$parts[3]"
            set -l matched 1
            if test (count $terms) -gt 0
                set -l lower_text (string lower -- "$text")
                for term in $terms
                    set -l lower_term (string lower -- "$term")
                    if not string match -q -- "*$lower_term*" "$lower_text"
                        set matched 0
                        break
                    end
                end
            end
            if test "$matched" = 1
                printf '%s\t%s\n' "$id" "$text"
            end
        end
    end

    function __todo_list_render
        set -l filter open
        set -l sort_mode pri
        set -l reverse 0
        set -l pri_filter ""
        set -l limit 0
        set -l page 1
        set -l show_id 1
        set -l color_mode auto
        set -l show_header 1
        set -l out_target stdout
        set -l terms

        set -l i 1
        set -l argc (count $argv)
        while test $i -le $argc
            set -l arg "$argv[$i]"
            switch "$arg"
                case -a --all
                    set filter all
                case --open
                    set filter open
                case --done --closed
                    set filter done
                case -r --reverse
                    set reverse 1
                case -s --sort
                    set sort_mode pri
                case --sort-id
                    set sort_mode id
                case --no-id
                    set show_id 0
                case --no-color
                    set color_mode never
                case --no-header
                    set show_header 0
                case --tty
                    set out_target tty
                case -p --priority
                    if test (math "$i + 1") -le $argc
                        set i (math "$i + 1")
                        set pri_filter (string upper -- "$argv[$i]" | string replace -ra '[()]' '')
                    end
                case -n --limit
                    if test (math "$i + 1") -le $argc
                        set i (math "$i + 1")
                        set limit "$argv[$i]"
                    end
                case --page
                    if test (math "$i + 1") -le $argc
                        set i (math "$i + 1")
                        set page "$argv[$i]"
                    end
                case -q --query
                    if test (math "$i + 1") -le $argc
                        set i (math "$i + 1")
                        set -a terms "$argv[$i]"
                    end
                case '--*'
                    if string match -qr '^--[0-9]+$' -- "$arg"
                        set limit (string sub -s 3 -- "$arg")
                    end
                case '*'
                    set -a terms "$arg"
            end
            set i (math "$i + 1")
        end

        set -l tab (printf '\t')

        set -l items (__todo_query_items "$filter" "$sort_mode" "$reverse" "$pri_filter" $terms)
        set -l total (count $items)

        set -l start_idx 1
        set -l end_idx $total
        if string match -qr '^[1-9][0-9]*$' -- "$limit"
            if not string match -qr '^[1-9][0-9]*$' -- "$page"
                set page 1
            end
            set start_idx (math "($page - 1) * $limit + 1")
            set end_idx (math "$start_idx + $limit - 1")
            if test $end_idx -gt $total
                set end_idx $total
            end
        end

        set -l width (math (string length -- "$total") + 0)
        if test $width -lt 1
            set width 1
        end
        # compute max id width across matched items
        for row in $items
            set -l parts (string split -m 1 "$tab" -- "$row")
            set -l idlen (string length -- "$parts[1]")
            if test $idlen -gt $width
                set width $idlen
            end
        end

        if test $total -eq 0
            echo "(no matching tasks)"
            return 0
        end

        if test $start_idx -gt $total
            echo "(page $page is empty)"
            return 0
        end

        set -l use_color 0
        if test "$color_mode" = auto; and __todo_use_color "$out_target"
            set use_color 1
        end

        for row in $items[$start_idx..$end_idx]
            set -l parts (string split -m 1 "$tab" -- "$row")
            set -l id "$parts[1]"
            set -l text "$parts[2]"
            set -l styled (__todo_style_line "$text" "$use_color")
            if test "$show_id" = 1
                printf '[%*s] %s\n' "$width" "$id" "$styled"
            else
                printf '%s\n' "$styled"
            end
        end

        if string match -qr '^[1-9][0-9]*$' -- "$limit"; and test $total -gt $limit
            set -l total_pages (math "ceil($total / $limit)")
            printf 'page %d/%d (%d total)\n' "$page" "$total_pages" "$total"
        end
    end

    function __todo_cli_help
        echo "TODO v$__todo_version — single-file todo.txt manager"
        echo ""
        echo "Usage:"
        echo "  todo                                Interactive capture prompt (UI)"
        echo "  todo > file.txt                     Prompt on tty, write task to file"
        echo "  todo add [-p A-Z] <text>...         Add a new task"
        echo "  todo ls [-a|--done|--open] [-p A]   List tasks"
        echo "          [-n <limit>] [--page <n>] [-r] [--no-id] [--no-color] [query...]"
        echo "  todo show <id> [--raw] [--path]     Show a single task"
        echo "  todo do <id>...                     Mark task(s) as done"
        echo "  todo undo <id>...                   Mark completed task(s) as open"
        echo "  todo pri <id> <A-Z|->               Set or clear task priority"
        echo "  todo edit [id] [new text...]        Edit task inline or in editor"
        echo "  todo delete <id>... [-f|--force]    Delete task(s)"
        echo "  todo search <query>... [-a|--done]  Search tasks"
        echo "  todo count [--open|--done|--all]    Count tasks"
        echo "  todo archive                        Move done tasks to done.txt"
        echo "  todo browse [--host H] [--port P]   Start nb-style web interface"
        echo "              [--limit N] [-g|--gui] [--print]"
        echo "  todo settings [list|get|set|edit|init|path]"
        echo "  todo help | version"
        echo ""
        echo "Config: $__todo_config_file"
        echo "File:   $__todo_file"
    end

    function __todo_settings
        set -l action list
        if set -q argv[1]
            set action "$argv[1]"
        end

        switch "$action"
            case path
                echo "$__todo_config_file"
            case list show ''
                echo "config:               $__todo_config_file"
                echo "TODO_FILE:            $__todo_file"
                echo "TODO_DONE_FILE:       $__todo_done_file"
                echo "TODO_AUTO_DATE:       $__todo_auto_date"
                echo "TODO_DATE_POSITION:   $__todo_date_position"
                echo "TODO_ARCHIVE_ON_DONE: $__todo_archive_on_done"
                echo "TODO_LATEST_COUNT:    $__todo_latest_count"
                echo "TODO_WEB_HOST:        $__todo_web_host"
                echo "TODO_WEB_PORT:        $__todo_web_port"
                echo "TODO_WEB_LIMIT:       $__todo_web_limit"
                echo "TODO_COLOR_PRIMARY:   $__todo_color_primary"
                echo "TODO_NO_COLOR:        $__todo_no_color"
                echo "TODO_EDITOR:          $__todo_editor"
            case get
                if not set -q argv[2]
                    echo "Usage: todo settings get <KEY>" >&2
                    return 1
                end
                set -l key "$argv[2]"
                switch "$key"
                    case TODO_FILE
                        echo "$__todo_file"
                    case TODO_DONE_FILE
                        echo "$__todo_done_file"
                    case TODO_AUTO_DATE
                        echo "$__todo_auto_date"
                    case TODO_DATE_POSITION
                        echo "$__todo_date_position"
                    case TODO_ARCHIVE_ON_DONE
                        echo "$__todo_archive_on_done"
                    case TODO_LATEST_COUNT
                        echo "$__todo_latest_count"
                    case TODO_WEB_HOST
                        echo "$__todo_web_host"
                    case TODO_WEB_PORT
                        echo "$__todo_web_port"
                    case TODO_WEB_LIMIT
                        echo "$__todo_web_limit"
                    case TODO_COLOR_PRIMARY
                        echo "$__todo_color_primary"
                    case TODO_NO_COLOR
                        echo "$__todo_no_color"
                    case TODO_EDITOR
                        echo "$__todo_editor"
                    case '*'
                        echo "Unknown setting: $key" >&2
                        return 1
                end
            case init
                set -l cdir (command dirname -- "$__todo_config_file")
                if not test -d "$cdir"
                    command mkdir -p -- "$cdir"
                end
                if test -f "$__todo_config_file"
                    echo "Config already exists: $__todo_config_file"
                    return 0
                end
                begin
                    echo "# todo configuration"
                    echo "# Environment overrides take precedence over these defaults."
                    echo 'set -q TODO_FILE; or set -gx TODO_FILE "$HOME/todo.txt"'
                    echo 'set -q TODO_DONE_FILE; or set -gx TODO_DONE_FILE "$HOME/done.txt"'
                    echo "set -q TODO_AUTO_DATE; or set -gx TODO_AUTO_DATE 0"
                    echo 'set -q TODO_DATE_POSITION; or set -gx TODO_DATE_POSITION "prepend"'
                    echo "set -q TODO_ARCHIVE_ON_DONE; or set -gx TODO_ARCHIVE_ON_DONE 0"
                    echo "set -q TODO_LATEST_COUNT; or set -gx TODO_LATEST_COUNT 5"
                    echo "set -q TODO_WEB_HOST; or set -gx TODO_WEB_HOST 127.0.0.1"
                    echo "set -q TODO_WEB_PORT; or set -gx TODO_WEB_PORT 6789"
                    echo "set -q TODO_WEB_LIMIT; or set -gx TODO_WEB_LIMIT 30"
                    echo 'set -q TODO_COLOR_PRIMARY; or set -gx TODO_COLOR_PRIMARY "#4385BE"'
                    echo "set -q TODO_NO_COLOR; or set -gx TODO_NO_COLOR 0"
                end > "$__todo_config_file"
                echo "Created $__todo_config_file"
            case set
                if test (count $argv) -lt 3
                    echo "Usage: todo settings set <KEY> <VALUE>" >&2
                    return 1
                end
                set -l key "$argv[2]"
                set -l val (string join ' ' -- $argv[3..-1])
                if not string match -qr '^TODO_[A-Z_]+$' -- "$key"
                    echo "Invalid setting key: $key (expected TODO_*)" >&2
                    return 1
                end
                if test "$key" = TODO_DATE_POSITION
                    set val (string lower -- "$val")
                    if test "$val" != prepend; and test "$val" != append
                        echo "TODO_DATE_POSITION must be 'prepend' or 'append'." >&2
                        return 1
                    end
                end
                set -l cdir (command dirname -- "$__todo_config_file")
                if not test -d "$cdir"
                    command mkdir -p -- "$cdir"
                end
                if not test -f "$__todo_config_file"
                    echo "# todo configuration" > "$__todo_config_file"
                end
                set -l escaped (string escape -- "$val")
                set -l newline "set -gx $key $escaped"
                set -l tmp (command mktemp "$cdir/.config.XXXXXX")
                TODO_REPL="$newline" command awk -v k="$key" '
                    BEGIN { found = 0 }
                    $0 ~ ("^[[:space:]]*(set[[:space:]]+-[a-z]+[[:space:]]+" k "([[:space:]]|$)|set[[:space:]]+-q[[:space:]]+" k ";)") {
                        print ENVIRON["TODO_REPL"]
                        found = 1
                        next
                    }
                    { print }
                    END { if (!found) print ENVIRON["TODO_REPL"] }
                ' "$__todo_config_file" > "$tmp"
                if test $status -ne 0
                    command rm -f -- "$tmp"
                    return 1
                end
                command mv -f -- "$tmp" "$__todo_config_file"
                echo "Set $key=$val in $__todo_config_file"
            case edit
                set -l cdir (command dirname -- "$__todo_config_file")
                if not test -d "$cdir"
                    command mkdir -p -- "$cdir"
                end
                if not test -f "$__todo_config_file"
                    __todo_settings init
                end
                if test -z "$__todo_editor"
                    echo "No editor configured. Set TODO_EDITOR or EDITOR." >&2
                    return 1
                end
                eval "$__todo_editor" (string escape -- "$__todo_config_file")
            case '*'
                echo "Usage: todo settings [list|get|set|edit|init|path]" >&2
                return 1
        end
    end

    function __todo_prompt
        # Non-interactive stdin: read lines from stdin and add them
        if not isatty stdin
            while read -l line
                set -l trimmed (string trim -- "$line")
                if test -z "$trimmed"
                    continue
                end
                if string match -qr '^!\s*' -- "$trimmed"
                    set trimmed (string replace -r '^!\s*' '' -- "$trimmed" | string trim)
                    if test -z "$trimmed"
                        continue
                    end
                end
                set -l id (__todo_append_line "$trimmed")
                if isatty stdout
                    set -l _c 0
                    __todo_use_color stdout; and set _c 1
                    echo "Added [$id]: "(__todo_style_line "$trimmed" "$_c")
                else
                    printf '%s\n' "$trimmed"
                end
            end
            return 0
        end

        set -l has_tty 0
        if test -w /dev/tty
            set has_tty 1
        end

        set -l stdout_is_tty 0
        if isatty stdout
            set stdout_is_tty 1
        end

        set -l ghost "(A) task +project @context #tag due:YYYY-MM-DD"
        set -l format_guide "! note  /search"

        # Raw-mode TUI engine: standard todo.txt, Tab done toggle, <> priority rotate,
        # live ripgrep /search, background badges, incremental prompts, multi-add.
        set -l tui_py '
import collections, datetime, fcntl, os, re, select, shutil, struct, subprocess, sys, tempfile, termios, tty, unicodedata

TODO_FILE = os.environ["TODO_FILE"]
DONE_FILE = os.environ.get("TODO_DONE_FILE", "")
LATEST_COUNT = int(os.environ.get("TODO_LATEST_COUNT", "5") or "5")
VERSION = os.environ.get("TODO_VERSION", "0.1.0")
GHOST = os.environ.get("TODO_GHOST", "(A) task +project @context #tag due:YYYY-MM-DD")
FORMAT_GUIDE = os.environ.get("TODO_FORMAT_GUIDE", "! note  /search")
AUTO_DATE = os.environ.get("TODO_AUTO_DATE", "0") == "1"
DATE_POSITION = os.environ.get("TODO_DATE_POSITION", "prepend")
MULTI_ADD = os.environ.get("TODO_MULTI", "1") == "1"
RG_BIN = shutil.which("rg")

NOTE_RE = re.compile(r"^!\s*")
PRI_RE = re.compile(r"^\(([A-Z])\)(?=\s|$)")
PRI_PREFIX_RE = re.compile(r"^\(([A-Z])\)\s+")
DONE_RE = re.compile(r"^x(?:\s+(\d{4}-\d{2}-\d{2}))?(?:\s+|$)")
DUE_RE = re.compile(r"(?:^|\s)due:(\S+)")
DATE_PREFIX_RE = re.compile(r"^\d{4}-\d{2}-\d{2}(?=\s|$)")
PROJ_TOK_RE = re.compile(r"(?:^|\s)(\+\S+)")
CTX_TOK_RE = re.compile(r"(?:^|\s)(@\S+)")
TAG_TOK_RE = re.compile(r"(?:^|\s)(#\S+)")
META_RE = re.compile(r"(?:^|\s)([A-Za-z][A-Za-z0-9_-]*:(?!//)\S*)")

DUE_PRESETS = ["today", "tomorrow", "+3d", "+1w"]
PROP_META = {
    "project": {"sigil": "+", "label": "Project", "fallback": "+project"},
    "context": {"sigil": "@", "label": "Context", "fallback": "@context"},
    "tag": {"sigil": "#", "label": "Tag", "fallback": "#tag"},
    "due": {"sigil": "", "label": "Due", "fallback": "YYYY-MM-DD"},
}

def read_file_lines(path):
    if not path or not os.path.exists(path):
        return []
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return [ln.rstrip("\r\n") for ln in f.readlines()]

def read_lines():
    return read_file_lines(TODO_FILE)

def write_lines_atomic(lines):
    parent = os.path.dirname(os.path.abspath(TODO_FILE)) or "."
    os.makedirs(parent, exist_ok=True)
    fd_t, tmp_path = tempfile.mkstemp(prefix=".todo.", dir=parent)
    try:
        with os.fdopen(fd_t, "w", encoding="utf-8", newline="\n") as f:
            for ln in lines:
                f.write(ln + "\n")
        os.replace(tmp_path, TODO_FILE)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise

def scan_options():
    counts = {
        "project": collections.Counter(),
        "context": collections.Counter(),
        "tag": collections.Counter(),
    }
    sources = read_file_lines(TODO_FILE)
    if DONE_FILE and DONE_FILE != TODO_FILE:
        sources.extend(read_file_lines(DONE_FILE))
    for ln in sources:
        for tok in PROJ_TOK_RE.findall(ln):
            if len(tok) > 1:
                counts["project"][tok] += 1
        for tok in CTX_TOK_RE.findall(ln):
            if len(tok) > 1:
                counts["context"][tok] += 1
        for tok in TAG_TOK_RE.findall(ln):
            if len(tok) > 1:
                counts["tag"][tok] += 1
    out = {}
    for k in ("project", "context", "tag"):
        out[k] = [tok for tok, _ in sorted(counts[k].items(), key=lambda kv: (-kv[1], kv[0].lower()))]
    out["due"] = list(DUE_PRESETS)
    return out

def toggle_done_text(text):
    if DONE_RE.match(text):
        body = DONE_RE.sub("", text, count=1)
        return body, "OPEN"
    body = PRI_PREFIX_RE.sub("", text, count=1)
    return f"x {datetime.date.today().isoformat()} {body}", "DONE"

def get_pri(text):
    if DONE_RE.match(text):
        return ""
    m = PRI_PREFIX_RE.match(text)
    return m.group(1) if m else ""

def set_pri(text, pri):
    if DONE_RE.match(text):
        return text
    body = PRI_PREFIX_RE.sub("", text, count=1)
    return f"({pri}) {body}" if pri else body

def rotate_pri(cur, direction):
    order = ["", "A", "B", "C"]
    if cur in order:
        idx = order.index(cur)
        return order[(idx + direction) % len(order)]
    code = ord(cur)
    if direction < 0:
        return chr(code - 1) if code > ord("A") else ""
    return chr(code + 1) if code < ord("Z") else ""

def is_note_input(text):
    return NOTE_RE.match(text) is not None

def strip_note_prefix(text):
    return NOTE_RE.sub("", text, count=1).strip()

def get_due(text):
    m = DUE_RE.search(text)
    return m.group(1) if m else ""

def parse_schedule(raw):
    s = raw.strip().lower()
    if not s or s in ("clear", "none", "-"):
        return ""
    resolved = parse_nl_date(s)
    if resolved:
        return resolved
    raise ValueError("Use YYYY-MM-DD, today, tomorrow, friday, in 3d, +Nd, or clear")

def apply_due(text, due_val):
    cleaned = re.sub(r"(^|\s)due:\S+", "", text).strip()
    cleaned = re.sub(r"  +", " ", cleaned)
    if due_val:
        return f"{cleaned} due:{due_val}" if cleaned else f"due:{due_val}"
    return cleaned

def missing_props(text):
    missing = []
    if not PROJ_TOK_RE.search(text):
        missing.append("project")
    if not CTX_TOK_RE.search(text):
        missing.append("context")
    if not TAG_TOK_RE.search(text):
        missing.append("tag")
    if not DUE_RE.search(text):
        missing.append("due")
    return missing

def highlight_slice(text, win_start, win_end, reverse=False, bg=False):
    if not text or win_start >= win_end:
        return ""
    styles = [""] * len(text)

    if text.startswith("/"):
        for i in range(len(text)):
            styles[i] = "\033[1;31m" if i == 0 else "\033[31m"
    else:
        offset = 0
        is_done = False
        nm_re = NOTE_RE.match(text)
        if nm_re:
            styles[0] = "\033[1;94m"
            offset = nm_re.end()
        elif DONE_RE.match(text):
            is_done = True
            for i in range(len(text)):
                styles[i] = "\033[2;9m"

        if not is_done:
            pm = PRI_RE.match(text[offset:])
            if pm:
                p = pm.group(1)
                if bg:
                    code = "\033[1;97;41m" if p == "A" else ("\033[1;30;43m" if p == "B" else ("\033[1;97;44m" if p == "C" else "\033[1;30;47m"))
                else:
                    code = "\033[1;31m" if p == "A" else ("\033[1;33m" if p == "B" else ("\033[1;34m" if p == "C" else "\033[1m"))
                for i in range(offset + pm.start(), offset + pm.end()):
                    styles[i] = code
                offset += pm.end()
                while offset < len(text) and text[offset] == " ":
                    offset += 1
            dm = DATE_PREFIX_RE.match(text[offset:])
            if dm:
                for i in range(offset + dm.start(), offset + dm.end()):
                    styles[i] = "\033[2m"

            palette = (
                (PROJ_TOK_RE, "\033[97;44m"),
                (CTX_TOK_RE, "\033[30;46m"),
                (TAG_TOK_RE, "\033[97;45m"),
                (META_RE, "\033[30;43m"),
            ) if bg else (
                (PROJ_TOK_RE, "\033[34m"),
                (CTX_TOK_RE, "\033[36m"),
                (TAG_TOK_RE, "\033[35m"),
                (META_RE, "\033[33m"),
            )
            for rx, code in palette:
                for m in rx.finditer(text):
                    for i in range(m.start(1), m.end(1)):
                        styles[i] = code

    reset = "\033[0;7m" if reverse else "\033[0m"
    out = ["\033[7m"] if reverse else []
    cur_style = ""
    for i in range(max(0, win_start), min(len(text), win_end)):
        st = styles[i]
        if st != cur_style:
            if cur_style:
                out.append(reset)
            if st:
                out.append(st)
            cur_style = st
        out.append(text[i])
    if cur_style or reverse:
        out.append("\033[0m")
    return "".join(out)

pinned_ids = set()

def search_tasks(pattern):
    if not pattern:
        return load_latest()
    results = []
    if RG_BIN and os.path.exists(TODO_FILE):
        try:
            proc = subprocess.run(
                [RG_BIN, "-n", "--no-heading", "--color=never", "-i", "--", pattern, TODO_FILE],
                capture_output=True, text=True, timeout=2.0,
            )
            if proc.returncode == 0:
                for ln in proc.stdout.splitlines():
                    parts = ln.split(":", 1)
                    if len(parts) == 2 and parts[0].isdigit():
                        txt = strip_bullet(parts[1])
                        if txt.strip() and not DATE_HEADER_RE.match(txt):
                            results.append((int(parts[0]), txt))
                return results[:LATEST_COUNT]
            if proc.returncode == 1:
                return []
        except (OSError, subprocess.SubprocessError):
            pass
    # Fallback when rg is unavailable or pattern is a partial regex
    try:
        rx = re.compile(pattern, re.I)
        matcher = lambda s: rx.search(s) is not None
    except re.error:
        low = pattern.lower()
        matcher = lambda s: low in s.lower()
    for idx, ln in enumerate(read_lines(), start=1):
        plain = strip_bullet(ln)
        if plain.strip() and not DATE_HEADER_RE.match(plain) and matcher(plain):
            results.append((idx, plain))
            if len(results) >= LATEST_COUNT:
                break
    return results

def load_latest():
    lines = read_lines()
    rows = []
    for idx, ln in enumerate(lines, start=1):
        if not ln.strip() or DATE_HEADER_RE.match(ln):
            continue
        plain = strip_bullet(ln)
        is_done = DONE_RE.match(plain) is not None
        if is_done and idx not in pinned_ids:
            continue
        if is_done:
            key = (2, "Z", idx)
        else:
            pri = get_pri(plain)
            key = (0, pri, idx) if pri else (1, "Z", idx)
        rows.append((key, idx, plain))
    rows.sort(key=lambda r: r[0])
    return [(r[1], r[2]) for r in rows[:LATEST_COUNT]]

def char_width(ch):
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1

def wrap_spans(text, max_w):
    if max_w < 4:
        max_w = 4
    if not text:
        return [(0, 0)]
    spans = []
    n = len(text)
    i = 0
    while i < n:
        w = 0
        j = i
        last_space = -1
        while j < n:
            cw = char_width(text[j])
            if w + cw > max_w:
                break
            if text[j] == " ":
                last_space = j
            w += cw
            j += 1
        if j == n:
            spans.append((i, n))
            break
        if j == i:
            spans.append((i, i + 1))
            i += 1
            continue
        if last_space > i:
            spans.append((i, last_space))
            i = last_space + 1
            while i < n and text[i] == " ":
                i += 1
        else:
            spans.append((i, j))
            i = j
    return spans or [(0, 0)]

def disp_width(text):
    return sum(char_width(ch) for ch in text)

def wrap_input_spans(text, max_w):
    if max_w < 4:
        max_w = 4
    if not text:
        return [(0, 0)]
    spans = []
    n = len(text)
    i = 0
    while i < n:
        w = 0
        j = i
        last_space = -1
        while j < n:
            cw = char_width(text[j])
            if w + cw > max_w:
                break
            if text[j] == " ":
                last_space = j
            w += cw
            j += 1
        if j == n:
            spans.append((i, n))
            break
        if j == i:
            spans.append((i, i + 1))
            i += 1
            continue
        if last_space >= i and last_space < j:
            spans.append((i, last_space + 1))
            i = last_space + 1
        else:
            spans.append((i, j))
            i = j
    return spans or [(0, 0)]

def clip(text, max_w):
    if max_w < 4:
        max_w = 4
    if len(text) <= max_w:
        return text
    return text[:max_w - 1] + "…"

def get_winsize(fd_t):
    try:
        packed = fcntl.ioctl(fd_t, termios.TIOCGWINSZ, b"\x00" * 8)
        rows, cols = struct.unpack("HHHH", packed)[:2]
        if rows > 0 and cols > 0:
            return rows, cols
    except OSError:
        pass
    return 24, 80

fd = os.open("/dev/tty", os.O_RDWR)
old = termios.tcgetattr(fd)
pending_bytes = bytearray()

def write_tty(s):
    os.write(fd, s.encode("utf-8", "replace"))

def read_byte():
    if pending_bytes:
        return bytes([pending_bytes.pop(0)])
    data = os.read(fd, 1)
    if not data:
        return None
    return data

def read_key():
    b = read_byte()
    if b is None:
        return ("EOF", "")
    v = b[0]
    if v == 0x1b:
        r, _, _ = select.select([fd], [], [], 0.05)
        if not r and not pending_bytes:
            return ("ESC", "")
        b1 = read_byte()
        if b1 == b"[":
            seq = ""
            while True:
                r2, _, _ = select.select([fd], [], [], 0.05)
                if not r2 and not pending_bytes:
                    break
                b2 = read_byte()
                if b2 is None:
                    break
                c2 = chr(b2[0])
                seq += c2
                if c2.isalpha() or c2 == "~":
                    break
            return ("CSI", seq)
        if b1 is not None:
            pending_bytes.insert(0, b1[0])
        return ("ESC", "")
    if v == 0x09:
        return ("TAB", "")
    if v == 0x0d or v == 0x0a:
        return ("ENTER", "")
    if v == 0x03:
        return ("CTRL_C", "")
    if v == 0x04:
        return ("CTRL_D", "")
    if v in (0x7f, 0x08):
        return ("BACKSPACE", "")
    if v == 0x01:
        return ("CTRL_A", "")
    if v == 0x05:
        return ("CTRL_E", "")
    if v == 0x15:
        return ("CTRL_U", "")
    if v == 0x0b:
        return ("CTRL_K", "")
    if v == 0x17:
        return ("CTRL_W", "")
    if v < 0x80:
        return ("CHAR", chr(v)) if v >= 32 else ("OTHER", "")
    if (v & 0xE0) == 0xC0:
        need = 1
    elif (v & 0xF0) == 0xE0:
        need = 2
    elif (v & 0xF8) == 0xF0:
        need = 3
    else:
        return ("OTHER", "")
    raw = bytearray(b)
    for _ in range(need):
        nb = read_byte()
        if nb is None:
            break
        raw.extend(nb)
    return ("CHAR", raw.decode("utf-8", "replace"))

# Modes: "input", "list", "edit", "schedule", "confirm_delete", "prop"
mode = "input"
buf = []
pos = 0
sel = 0
search_query = ""
latest = load_latest()
options = scan_options()
target_id = None
target_text = ""
status_msg = ""
prev_rows = 0
cur_row = 0
draft = ""
prop_queue = []
prop_idx = 0
tab_state = None

def is_searching():
    if mode == "input":
        return len(buf) > 0 and buf[0] == "/"
    return bool(search_query)

def refresh_items():
    global latest
    if is_searching():
        q = "".join(buf)[1:] if (mode == "input" and buf and buf[0] == "/") else search_query
        latest = search_tasks(q)
    else:
        latest = load_latest()

def current_prop():
    if mode == "prop" and 0 <= prop_idx < len(prop_queue):
        return prop_queue[prop_idx]
    if mode == "schedule":
        return "due"
    return None

def token_bounds_before_cursor():
    end = pos
    start = end
    while start > 0 and buf[start - 1] != " ":
        start -= 1
    return start, end, "".join(buf[start:end])

def find_completions():
    if mode not in ("input", "edit", "prop", "schedule"):
        return 0, 0, "", []
    if pos < len(buf) and buf[pos] != " ":
        return 0, 0, "", []
    start, end, tok = token_bounds_before_cursor()
    if mode in ("input", "edit"):
        if not tok or (mode == "input" and buf and buf[0] == "/"):
            return start, end, tok, []
        if tok.startswith("+"):
            pool = options["project"]
        elif tok.startswith("@"):
            pool = options["context"]
        elif tok.startswith("#"):
            pool = options["tag"]
        elif tok.lower().startswith("due:"):
            pool = ["due:" + d for d in options["due"]]
        else:
            return start, end, tok, []
        low = tok.lower()
        matches = [c for c in pool if c.lower().startswith(low)]
        return start, end, tok, matches

    pkey = current_prop()
    if not pkey:
        return start, end, tok, []
    pool = options.get(pkey, [])
    sigil = PROP_META[pkey]["sigil"]
    if not tok:
        return start, end, tok, list(pool)
    low = tok.lower()
    if sigil and not tok.startswith(sigil):
        matches = [c for c in pool if c[1:].lower().startswith(low)]
    else:
        matches = [c for c in pool if c.lower().startswith(low)]
    return start, end, tok, matches

def ghost_suffix():
    if pos != len(buf):
        return ""
    start, end, tok, matches = find_completions()
    if not matches or not tok:
        return ""
    if tab_state is not None:
        cands, tidx, _, _ = tab_state
        cand = cands[tidx]
    else:
        cand = matches[0]
    if cand.lower().startswith(tok.lower()):
        return cand[len(tok):]
    pkey = current_prop()
    if pkey:
        sigil = PROP_META[pkey]["sigil"]
        if sigil and cand.startswith(sigil) and cand[1:].lower().startswith(tok.lower()):
            return cand[1 + len(tok):]
    return ""

def handle_tab():
    global buf, pos, tab_state
    if tab_state is not None:
        cands, tidx, start, cur_end = tab_state
        if not cands:
            return
        tidx = (tidx + 1) % len(cands)
        repl = cands[tidx]
        buf[start:cur_end] = list(repl)
        pos = start + len(repl)
        tab_state = (cands, tidx, start, pos)
        return
    start, end, tok, matches = find_completions()
    if not matches:
        return
    repl = matches[0]
    buf[start:end] = list(repl)
    pos = start + len(repl)
    tab_state = (matches, 0, start, pos)

def edit_input(key, val):
    global pos
    if key == "CHAR":
        buf.insert(pos, val)
        pos += 1
    elif key == "BACKSPACE":
        if pos > 0:
            del buf[pos - 1]
            pos -= 1
    elif key == "CTRL_D":
        if pos < len(buf):
            del buf[pos]
    elif key == "CTRL_A":
        pos = 0
    elif key == "CTRL_E":
        pos = len(buf)
    elif key == "CTRL_U":
        buf.clear()
        pos = 0
    elif key == "CTRL_K":
        del buf[pos:]
    elif key == "CTRL_W":
        while pos > 0 and buf[pos - 1] == " ":
            del buf[pos - 1]
            pos -= 1
        while pos > 0 and buf[pos - 1] != " ":
            del buf[pos - 1]
            pos -= 1
    elif key == "CSI":
        if val == "D" and pos > 0:
            pos -= 1
        elif val == "C" and pos < len(buf):
            pos += 1
        elif val in ("H", "1~", "7~"):
            pos = 0
        elif val in ("F", "4~", "8~"):
            pos = len(buf)
        elif val == "3~" and pos < len(buf):
            del buf[pos]

def swap_items(idx_a, idx_b):
    global latest
    id_a, _ = latest[idx_a]
    id_b, _ = latest[idx_b]
    lines = read_lines()
    if id_a < 1 or id_b < 1 or id_a > len(lines) or id_b > len(lines):
        return False
    plain_a = strip_bullet(lines[id_a - 1])
    plain_b = strip_bullet(lines[id_b - 1])
    pri_a = get_pri(plain_a)
    pri_b = get_pri(plain_b)
    new_a = plain_a
    new_b = plain_b
    if pri_a != pri_b:
        new_a = set_pri(new_a, pri_b)
        new_b = set_pri(new_b, pri_a)
    lines[id_a - 1] = add_bullet(new_b)
    lines[id_b - 1] = add_bullet(new_a)
    write_lines_atomic(lines)
    refresh_items()
    return True

def render(final_clear_sel=False):
    global prev_rows, cur_row
    rows, cols = get_winsize(fd)
    # Cap content measure to half the screen on wide terminals (>= 100 cols)
    content_w = max(50, cols // 2) if cols >= 100 else cols
    max_w = max(8, content_w - 3)
    max_item_w = max(8, content_w - 2)

    out = []
    if prev_rows > 0:
        if cur_row > 0:
            out.append(f"\033[{cur_row}A")
        out.append("\r")

    cur_buf_str = "".join(buf)
    in_note_mode = mode in ("input", "edit") and cur_buf_str.startswith("!")
    if in_note_mode:
        frame_bar = "\033[94m┃\033[0m "
    elif is_searching():
        frame_bar = "\033[31m┃\033[0m "
    else:
        frame_bar = "┃ "

    cur_col = 3
    cur_input_line = 0
    prompt_lines = []
    if mode in ("input", "edit", "schedule", "prop") and not final_clear_sel:
        if not buf:
            if mode == "input":
                g = GHOST
            elif mode == "schedule":
                g = options["due"][0] if options["due"] else "YYYY-MM-DD"
            elif mode == "prop":
                pkey = current_prop()
                pool = options.get(pkey, [])
                g = pool[0] if pool else PROP_META[pkey]["fallback"]
            else:
                g = ""
            g_spans = wrap_spans(g, max_w) if g else [(0, 0)]
            for sp_s, sp_e in g_spans:
                seg = g[sp_s:sp_e]
                prompt_lines.append(f"{frame_bar}\033[2m{seg}\033[22m" if seg else frame_bar)
            cur_input_line = 0
            cur_col = 3
        else:
            text = cur_buf_str
            in_spans = wrap_input_spans(text, max_w)
            suf = ghost_suffix()
            # Map cursor position `pos` to (line_idx, col)
            placed = False
            for li, (sp_s, sp_e) in enumerate(in_spans):
                if pos < sp_e or (li == len(in_spans) - 1 and pos == sp_e):
                    cur_input_line = li
                    cur_col = 3 + disp_width(text[sp_s:pos])
                    placed = True
                    break
            if not placed:
                cur_input_line = len(in_spans) - 1
                sp_s, sp_e = in_spans[-1]
                cur_col = 3 + disp_width(text[sp_s:sp_e])
            if cur_col > 3 + max_w:
                cur_col = 3 + max_w
            for li, (sp_s, sp_e) in enumerate(in_spans):
                seg_hl = highlight_slice(text, sp_s, sp_e)
                if li == len(in_spans) - 1 and suf:
                    used_w = disp_width(text[sp_s:sp_e])
                    rem = max_w - used_w
                    if rem > 0:
                        suf_view = suf if disp_width(suf) <= rem else suf[:rem]
                        seg_hl += f"\033[2m{suf_view}\033[22m"
                prompt_lines.append(f"{frame_bar}{seg_hl}")
    else:
        text = cur_buf_str
        if text:
            for sp_s, sp_e in wrap_input_spans(text, max_w):
                prompt_lines.append(f"{frame_bar}{highlight_slice(text, sp_s, sp_e)}")
        else:
            prompt_lines.append(frame_bar)
        cur_col = 3
        cur_input_line = 0

    def task_name(txt, limit_w):
        if not txt:
            return ""
        return clip(txt, max(10, min(32, limit_w)))

    sub_hint = ""
    extra_info = ""
    hint_w = max(10, content_w - 1)
    if status_msg:
        hint = clip(status_msg, hint_w)
    elif mode == "list":
        hint = clip("↑↓/jk move  Tab done  <> pri  e edit  d del  J/K order  s due  Esc back", hint_w)
    elif mode == "edit":
        hint = "Editing"
        sub_hint = clip("Enter save  Tab complete  Esc cancel", hint_w)
    elif mode == "schedule":
        c_prev = ", ".join(options["due"][:4])
        nm = task_name(target_text, content_w - 10)
        hint = "Schedule " + highlight_slice(nm, 0, len(nm), bg=False)
        sub_hint = clip(f"{c_prev}, clear  Enter save  Tab complete  Esc cancel", hint_w)
    elif mode == "prop" and not final_clear_sel:
        pkey = current_prop()
        if pkey:
            meta = PROP_META[pkey]
            pool = options.get(pkey, [])
            c_prev = ", ".join(pool[:5])
            lbl = meta["label"]
            if c_prev:
                hint = clip(f"{lbl}? ({c_prev})", hint_w)
                sub_hint = clip("Enter skip  Tab complete  Esc back", hint_w)
            else:
                fb = meta["fallback"]
                hint = clip(f"{lbl}? ({fb})", hint_w)
                sub_hint = clip("Enter skip  Esc back", hint_w)
            extra_info = "Draft: " + highlight_slice(draft, 0, max(10, content_w - 8))
        else:
            hint = clip(FORMAT_GUIDE, hint_w)
    elif mode == "confirm_delete":
        nm = task_name(target_text, content_w - 9)
        hint = "Delete " + highlight_slice(nm, 0, len(nm), bg=False) + "?"
        sub_hint = clip("Press y to confirm  any other key to cancel", hint_w)
    elif is_searching():
        hint = clip("Search (ripgrep)  ↓ select  Esc clear", hint_w)
    elif mode in ("input", "edit") and buf and buf[0] == "!":
        hint = clip("Note mode  Enter save  Esc clear", hint_w)
    else:
        hint = clip(FORMAT_GUIDE, hint_w)

    list_hdr = "\033[1;31mSearch:\033[0m" if is_searching() else "\033[1;31mLatest:\033[0m"

    lines_out = [
        f"\033[1;3mλ\033[22;23m v{VERSION}",
        "",
    ]
    lines_out.extend(prompt_lines)
    lines_out.extend([
        "",
        hint,
    ])
    if sub_hint:
        lines_out.append(f"\033[2m{sub_hint}\033[22m")
    if extra_info:
        lines_out.append(extra_info)
    lines_out.extend(["", list_hdr])
    if not latest:
        lines_out.append("◦ (no matches)" if is_searching() else "◦ (no open tasks)")
    else:
        for i, (_, txt) in enumerate(latest):
            is_sel = not final_clear_sel and mode in ("list", "confirm_delete") and i == sel
            spans = wrap_spans(txt, max_item_w)
            for li, (sp_s, sp_e) in enumerate(spans):
                prefix = "◦ " if li == 0 else "  "
                if is_sel:
                    colored = highlight_slice(txt, sp_s, sp_e, reverse=True)
                    lines_out.append(f"\033[7m{prefix}\033[0m{colored}")
                else:
                    colored = highlight_slice(txt, sp_s, sp_e)
                    lines_out.append(f"{prefix}{colored}")

    total = len(lines_out)
    for ln in lines_out:
        out.append(f"\r\033[K{ln}\r\n")

    extra = prev_rows - total
    if extra > 0:
        for _ in range(extra):
            out.append("\r\033[K\r\n")
        out.append(f"\033[{extra}A")

    prev_rows = total
    if final_clear_sel:
        out.append("\033[?25h")
        cur_row = total
    elif mode in ("input", "edit", "schedule", "prop"):
        target_row = 2 + cur_input_line
        up = total - target_row
        out.append(f"\033[{up}A\r\033[{cur_col}G\033[?25h")
        cur_row = target_row
    else:
        out.append("\033[?25l")
        cur_row = total

    write_tty("".join(out))

def finish(result_line, exit_code=0):
    render(final_clear_sel=True)
    if result_line is not None:
        sys.stdout.write(result_line)
        sys.stdout.flush()
    sys.exit(exit_code)

def append_task_local(text, force_note=False):
    clean = re.sub(r"[\r\n]+", " ", text).strip()
    if not clean:
        return None
    if force_note or is_note_input(clean):
        clean = strip_note_prefix(clean) if is_note_input(clean) else clean
        if not clean:
            return None
        lines = read_lines()
        new_lines, _ = insert_task_with_date(lines, clean, position=DATE_POSITION)
        write_lines_atomic(new_lines)
        return clean
    if AUTO_DATE and not DONE_RE.match(clean):
        today_s = datetime.date.today().isoformat()
        pm = PRI_PREFIX_RE.match(clean)
        if pm:
            body = clean[pm.end():]
            if not DATE_PREFIX_RE.match(body):
                clean = f"{pm.group(0)}{today_s} {body}"
        elif not DATE_PREFIX_RE.match(clean):
            clean = f"{today_s} {clean}"
    lines = read_lines()
    new_lines, _ = insert_task_with_date(lines, clean, position=DATE_POSITION)
    write_lines_atomic(new_lines)
    return clean

def commit_task(text, force_note=False):
    global latest, options, draft, prop_queue, prop_idx, mode, pos, status_msg, search_query
    if force_note or is_note_input(text):
        stripped = strip_note_prefix(text) if is_note_input(text) else text.strip()
        if not stripped:
            buf.clear()
            pos = 0
            render()
            return
        if not MULTI_ADD:
            draft = ""
            prop_queue = []
            prop_idx = 0
            mode = "input"
            finish("NOTE:" + stripped, 0)
        saved = append_task_local(stripped, force_note=True)
        buf.clear()
        pos = 0
        search_query = ""
        draft = ""
        prop_queue = []
        prop_idx = 0
        mode = "input"
        if saved:
            latest = load_latest()
            options = scan_options()
            status_msg = f"Added {clip(saved, 44)}"
        render()
        return
    if not MULTI_ADD:
        draft = ""
        prop_queue = []
        prop_idx = 0
        mode = "input"
        finish("ADD:" + text, 0)
    saved = append_task_local(text)
    buf.clear()
    pos = 0
    search_query = ""
    draft = ""
    prop_queue = []
    prop_idx = 0
    mode = "input"
    if saved:
        latest = load_latest()
        options = scan_options()
        status_msg = f"Added {clip(saved, 44)}"
    render()

try:
    tty.setraw(fd)
    render()
    while True:
        key, val = read_key()
        status_msg = ""

        if key != "TAB":
            tab_state = None

        if key == "CTRL_C":
            finish("QUIT", 0)

        if mode == "input":
            if key == "ESC":
                if buf and buf[0] in ("/", "!"):
                    buf.clear()
                    pos = 0
                    search_query = ""
                    latest = load_latest()
                render()
                continue
            if key == "TAB":
                handle_tab()
                render()
                continue
            if key == "EOF":
                if not buf:
                    finish("QUIT", 0)
                edit_input("CTRL_D", "")
                refresh_items()
                render()
                continue
            if key == "ENTER":
                text = "".join(buf).strip()
                if not text:
                    finish("QUIT", 0)
                if text.startswith("/"):
                    search_query = text[1:]
                    latest = search_tasks(search_query)
                    if latest:
                        sel = 0
                        mode = "list"
                    else:
                        status_msg = f"No matches for {clip(search_query, 32)}"
                    render()
                    continue
                if is_note_input(text):
                    commit_task(text, force_note=True)
                    continue
                text = replace_nl_dates(text)
                miss = missing_props(text)
                if miss:
                    draft = text
                    prop_queue = miss
                    prop_idx = 0
                    buf.clear()
                    pos = 0
                    mode = "prop"
                    options = scan_options()
                    render()
                    continue
                commit_task(text)
                continue
            if key == "CSI" and val == "B":
                if buf and buf[0] == "/":
                    search_query = "".join(buf)[1:]
                    latest = search_tasks(search_query)
                if latest:
                    mode = "list"
                    sel = max(0, min(sel, len(latest) - 1))
                render()
                continue
            edit_input(key, val)
            if buf and buf[0] == "/":
                search_query = "".join(buf)[1:]
                latest = search_tasks(search_query)
                sel = 0
            else:
                if search_query:
                    search_query = ""
                    latest = load_latest()
            render()
            continue

        if mode == "prop":
            if key == "TAB":
                handle_tab()
                render()
                continue
            if key == "ESC":
                buf = list(draft)
                pos = len(buf)
                draft = ""
                prop_queue = []
                prop_idx = 0
                mode = "input"
                render()
                continue
            if key == "EOF":
                if not buf:
                    buf = list(draft)
                    pos = len(buf)
                    draft = ""
                    prop_queue = []
                    prop_idx = 0
                    mode = "input"
                else:
                    edit_input("CTRL_D", "")
                render()
                continue
            if key == "ENTER":
                pkey = current_prop()
                raw_val = "".join(buf).strip()
                if pkey == "due":
                    if raw_val:
                        try:
                            due_val = parse_schedule(raw_val)
                        except ValueError as err:
                            status_msg = str(err)
                            render()
                            continue
                        if due_val:
                            draft = apply_due(draft, due_val)
                else:
                    sigil = PROP_META[pkey]["sigil"]
                    if raw_val:
                        toks = []
                        for piece in raw_val.split():
                            tok = piece if piece.startswith(sigil) else (sigil + piece)
                            if len(tok) > 1:
                                toks.append(tok)
                        if toks:
                            draft = draft + " " + " ".join(toks)
                buf.clear()
                pos = 0
                prop_idx += 1
                if prop_idx >= len(prop_queue):
                    final_draft = draft
                    commit_task(final_draft)
                    continue
                render()
                continue
            edit_input(key, val)
            render()
            continue

        if mode == "list":
            if key == "EOF":
                finish("QUIT", 0)
            if key == "ESC":
                mode = "input"
                render()
                continue
            if key == "CHAR" and val == "q":
                finish("QUIT", 0)
            if (key == "CSI" and val == "B") or (key == "CHAR" and val == "j"):
                if sel < len(latest) - 1:
                    sel += 1
                render()
                continue
            if (key == "CSI" and val == "A") or (key == "CHAR" and val == "k"):
                if sel > 0:
                    sel -= 1
                else:
                    mode = "input"
                render()
                continue
            if key == "TAB":
                if latest:
                    tid, cur_txt = latest[sel]
                    lines = read_lines()
                    if 1 <= tid <= len(lines):
                        plain = strip_bullet(lines[tid - 1])
                        new_txt, new_st = toggle_done_text(plain)
                        lines[tid - 1] = add_bullet(new_txt)
                        write_lines_atomic(lines)
                        if new_st == "DONE":
                            pinned_ids.add(tid)
                        else:
                            pinned_ids.discard(tid)
                        refresh_items()
                        for i, (lid, _) in enumerate(latest):
                            if lid == tid:
                                sel = i
                                break
                        status_msg = "Marked done" if new_st == "DONE" else "Reopened"
                render()
                continue
            if key == "CHAR" and val in ("<", ">"):
                if latest:
                    tid, cur_txt = latest[sel]
                    lines = read_lines()
                    if 1 <= tid <= len(lines):
                        plain = strip_bullet(lines[tid - 1])
                        if not DONE_RE.match(plain):
                            direction = -1 if val == "<" else 1
                            cur_p = get_pri(plain)
                            next_p = rotate_pri(cur_p, direction)
                            new_txt = set_pri(plain, next_p)
                            lines[tid - 1] = add_bullet(new_txt)
                            write_lines_atomic(lines)
                            refresh_items()
                            for i, (lid, _) in enumerate(latest):
                                if lid == tid:
                                    sel = i
                                    break
                            label = f"({next_p})" if next_p else "none"
                            status_msg = f"Priority {label}"
                render()
                continue
            if (key == "CHAR" and val == "e") or key == "ENTER":
                if latest:
                    target_id, target_text = latest[sel]
                    buf = list(target_text)
                    pos = len(buf)
                    mode = "edit"
                render()
                continue
            if key == "CHAR" and val == "d":
                if latest:
                    target_id, target_text = latest[sel]
                    mode = "confirm_delete"
                render()
                continue
            if key == "CHAR" and val == "J":
                if latest and sel < len(latest) - 1:
                    if swap_items(sel, sel + 1):
                        sel += 1
                render()
                continue
            if key == "CHAR" and val == "K":
                if latest and sel > 0:
                    if swap_items(sel, sel - 1):
                        sel -= 1
                render()
                continue
            if key == "CHAR" and val == "s":
                if latest:
                    target_id, target_text = latest[sel]
                    cur_due = get_due(target_text)
                    buf = list(cur_due)
                    pos = len(buf)
                    mode = "schedule"
                render()
                continue
            render()
            continue

        if mode == "confirm_delete":
            if key == "CHAR" and val in ("y", "Y"):
                lines = read_lines()
                if target_id and 1 <= target_id <= len(lines):
                    removed_name = clip(lines[target_id - 1], 40)
                    del lines[target_id - 1]
                    pinned_ids.discard(target_id)
                    write_lines_atomic(lines)
                    refresh_items()
                    options = scan_options()
                    if latest:
                        sel = min(sel, len(latest) - 1)
                        mode = "list"
                    else:
                        sel = 0
                        mode = "input"
                    status_msg = f"Deleted {removed_name}"
                else:
                    mode = "list"
            else:
                mode = "list"
            target_id = None
            target_text = ""
            render()
            continue

        if mode == "edit":
            if key == "TAB":
                handle_tab()
                render()
                continue
            if key == "EOF" or key == "ESC":
                buf.clear()
                pos = 0
                target_id = None
                target_text = ""
                mode = "list" if latest else "input"
                render()
                continue
            if key == "ENTER":
                new_text = "".join(buf).strip()
                if new_text and target_id:
                    lines = read_lines()
                    if 1 <= target_id <= len(lines):
                        lines[target_id - 1] = add_bullet(new_text)
                        write_lines_atomic(lines)
                        refresh_items()
                        options = scan_options()
                        for i, (lid, _) in enumerate(latest):
                            if lid == target_id:
                                sel = i
                                break
                        status_msg = f"Updated {clip(new_text, 40)}"
                buf.clear()
                pos = 0
                target_id = None
                target_text = ""
                mode = "list" if latest else "input"
                render()
                continue
            edit_input(key, val)
            render()
            continue

        if mode == "schedule":
            if key == "TAB":
                handle_tab()
                render()
                continue
            if key == "EOF" or key == "ESC":
                buf.clear()
                pos = 0
                target_id = None
                target_text = ""
                mode = "list" if latest else "input"
                render()
                continue
            if key == "ENTER":
                raw_due = "".join(buf).strip()
                try:
                    due_val = parse_schedule(raw_due)
                except ValueError as err:
                    status_msg = str(err)
                    render()
                    continue
                if target_id:
                    lines = read_lines()
                    if 1 <= target_id <= len(lines):
                        updated_line = add_bullet(apply_due(strip_bullet(lines[target_id - 1]), due_val))
                        lines[target_id - 1] = updated_line
                        write_lines_atomic(lines)
                        refresh_items()
                        options = scan_options()
                        for i, (lid, _) in enumerate(latest):
                            if lid == target_id:
                                sel = i
                                break
                        nm = clip(target_text, 36)
                        status_msg = f"Scheduled {nm} due:{due_val}" if due_val else f"Cleared due on {nm}"
                buf.clear()
                pos = 0
                target_id = None
                target_text = ""
                mode = "list" if latest else "input"
                render()
                continue
            edit_input(key, val)
            render()
            continue
finally:
    try:
        write_tty("\033[?25h")
    except OSError:
        pass
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
    os.close(fd)
'

        while true
            set -l result ""
            if test "$has_tty" = 1; and test "$TERM" != dumb; and command -sq python3
                set -l combined_tui "$__todo_nldate_py""$tui_py"
                set result (TODO_FILE="$__todo_file" \
                    TODO_DONE_FILE="$__todo_done_file" \
                    TODO_LATEST_COUNT="$__todo_latest_count" \
                    TODO_VERSION="$__todo_version" \
                    TODO_GHOST="$ghost" \
                    TODO_FORMAT_GUIDE="$format_guide" \
                    TODO_AUTO_DATE="$__todo_auto_date" \
                    TODO_DATE_POSITION="$__todo_date_position" \
                    TODO_MULTI="$stdout_is_tty" \
                    command python3 -c "$combined_tui")
                set -l rc $status
                if test "$rc" -ne 0
                    return 0
                end
            else
                set -l latest_items (__todo_query_items open pri 0 "")
                set -l tab (printf '\t')
                set -l out_stream /dev/tty
                if test "$has_tty" = 0
                    set out_stream /dev/stderr
                end
                begin
                    printf 'λ v%s\n\n%s\n\nLatest:\n' "$__todo_version" "$format_guide"
                    if test (count $latest_items) -eq 0
                        printf '◦ (no open tasks)\n'
                    else
                        set -l take $__todo_latest_count
                        if test (count $latest_items) -lt $take
                            set take (count $latest_items)
                        end
                        for row in $latest_items[1..$take]
                            set -l parts (string split -m 1 "$tab" -- "$row")
                            printf '◦ %s\n' "$parts[2]"
                        end
                    end
                    printf '\n┃ '
                end > "$out_stream"
                read -l _tmp
                set -l _rc $status
                set -l _tt (string trim -- "$_tmp")
                if test $_rc -ne 0; or test -z "$_tt"
                    return 0
                end
                set result "ADD:$_tt"
            end

            if test -z "$result"; or test "$result" = QUIT
                return 0
            end

            if string match -q 'NOTE:*' -- "$result"
                set -l trimmed (string sub -s 6 -- "$result")
                set -l new_id (__todo_append_line "$trimmed")
                if test "$stdout_is_tty" = 0
                    printf '%s\n' "$trimmed"
                else
                    set -l _c 0
                    __todo_use_color stdout; and set _c 1
                    echo "Added [$new_id] "(__todo_style_line "$trimmed" "$_c")
                end
                return 0
            end

            if string match -q 'ADD:*' -- "$result"
                set -l trimmed (string sub -s 5 -- "$result")
                if string match -qr '^!\s*' -- "$trimmed"
                    set trimmed (string replace -r '^!\s*' '' -- "$trimmed" | string trim)
                    if test -z "$trimmed"
                        continue
                    end
                end
                set -l new_id (__todo_append_line "$trimmed")
                if test "$stdout_is_tty" = 0
                    printf '%s\n' "$trimmed"
                else
                    set -l _c 0
                    __todo_use_color stdout; and set _c 1
                    echo "Added [$new_id] "(__todo_style_line "$trimmed" "$_c")
                end
                return 0
            end
            return 0
        end
    end

    function __todo_browse
        if not command -sq python3
            echo "todo browse requires python3." >&2
            return 1
        end

        set -l host "$__todo_web_host"
        set -l port "$__todo_web_port"
        set -l limit "$__todo_web_limit"
        set -l open_gui 0
        set -l print_only 0

        set -l i 1
        set -l argc (count $argv)
        while test $i -le $argc
            set -l arg "$argv[$i]"
            switch "$arg"
                case --host
                    if test (math "$i + 1") -le $argc
                        set i (math "$i + 1")
                        set host "$argv[$i]"
                    end
                case -p --port
                    if test (math "$i + 1") -le $argc
                        set i (math "$i + 1")
                        set port "$argv[$i]"
                    end
                case -n --limit
                    if test (math "$i + 1") -le $argc
                        set i (math "$i + 1")
                        set limit "$argv[$i]"
                    end
                case -g --gui --open
                    set open_gui 1
                case --print
                    set print_only 1
                case -h --help
                    echo "Usage: todo browse [--host HOST] [--port PORT] [--limit N] [-g|--gui] [--print]"
                    return 0
            end
            set i (math "$i + 1")
        end

        __todo_ensure_file

        set -l py_script '
import html
import os
import re
import tempfile
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlparse

TODO_FILE = os.environ["TODO_FILE"]
DONE_FILE = os.environ["TODO_DONE_FILE"]
HOST = os.environ["TODO_WEB_HOST"]
PORT = int(os.environ["TODO_WEB_PORT"])
DEFAULT_LIMIT = int(os.environ.get("TODO_WEB_LIMIT", "30") or "30")
AUTO_DATE = os.environ.get("TODO_AUTO_DATE", "0") == "1"
DATE_POSITION = os.environ.get("TODO_DATE_POSITION", "prepend")
ARCHIVE_ON_DONE = os.environ.get("TODO_ARCHIVE_ON_DONE", "0") == "1"
COLOR_PRIMARY = os.environ.get("TODO_COLOR_PRIMARY", "#4385BE")
VERSION = os.environ.get("TODO_VERSION", "0.1.0")
OPEN_GUI = os.environ.get("TODO_OPEN_GUI", "0") == "1"

if not re.match(r"^#[0-9a-fA-F]{3,6}$", COLOR_PRIMARY):
    COLOR_PRIMARY = "#4385BE"

TOKEN_RE = re.compile(
    r"(\+[A-Za-z0-9_.-]+|@[A-Za-z0-9_.-]+|#[A-Za-z0-9_.-]+|[A-Za-z][A-Za-z0-9_-]*:(?!//)[^\s]+)"
)
PRI_RE = re.compile(r"^\(([A-Z])\)\s+")
DATE_RE = re.compile(r"^(\d{4}-\d{2}-\d{2})\s+")
DATE_HEADER_RE = re.compile(r"^\d{4}-\d{2}-\d{2}\s*$")
BULLET_RE = re.compile(r"^[-*]\s+")
DONE_RE = re.compile(r"^x(?:\s+(\d{4}-\d{2}-\d{2}))?(?:\s+|$)")


def strip_bullet(text):
    return BULLET_RE.sub("", text, count=1)


def add_bullet(text):
    s = text.strip()
    if not s or DATE_HEADER_RE.match(s) or BULLET_RE.match(s):
        return s
    return "- " + s
URL_RE = re.compile(r"(https?://[^\s<>]+)")

FAVICON = (
    "data:image/svg+xml,"
    + quote(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 16 16\">"
        "<rect width=\"16\" height=\"16\" fill=\"#100F0F\"/>"
        "<text x=\"3\" y=\"12\" font-family=\"monospace\" font-size=\"12\" fill=\""
        + COLOR_PRIMARY
        + "\">›</text></svg>"
    )
)


def read_lines():
    if not os.path.exists(TODO_FILE):
        return []
    with open(TODO_FILE, "r", encoding="utf-8", errors="replace") as f:
        return [ln.rstrip("\r\n") for ln in f.readlines()]


def write_lines_atomic(lines):
    parent = os.path.dirname(os.path.abspath(TODO_FILE)) or "."
    os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".todo.", dir=parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
            for ln in lines:
                f.write(ln + "\n")
        os.replace(tmp_path, TODO_FILE)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def append_done_file(line):
    parent = os.path.dirname(os.path.abspath(DONE_FILE)) or "."
    os.makedirs(parent, exist_ok=True)
    with open(DONE_FILE, "a", encoding="utf-8", newline="\n") as f:
        f.write(line + "\n")


def parse_item(line_num, raw):
    is_done = False
    completed = ""
    created = ""
    pri = ""
    rest = strip_bullet(raw)

    dm = DONE_RE.match(rest)
    if dm:
        is_done = True
        completed = dm.group(1) or ""
        rest = rest[dm.end():]
        cm = DATE_RE.match(rest)
        if cm:
            created = cm.group(1)
            rest = rest[cm.end():]
    else:
        pm = PRI_RE.match(rest)
        if pm:
            pri = pm.group(1)
            rest = rest[pm.end():]
        cm = DATE_RE.match(rest)
        if cm:
            created = cm.group(1)
            rest = rest[cm.end():]

    projects = []
    contexts = []
    tags = []
    meta = []
    for m in TOKEN_RE.finditer(rest):
        tok = m.group(1)
        if tok.startswith("+") and len(tok) > 1:
            if tok not in projects:
                projects.append(tok)
        elif tok.startswith("@") and len(tok) > 1:
            if tok not in contexts:
                contexts.append(tok)
        elif tok.startswith("#") and len(tok) > 1:
            if tok not in tags:
                tags.append(tok)
        elif ":" in tok:
            meta.append(tok)

    return {
        "id": line_num,
        "raw": raw,
        "body": rest,
        "done": is_done,
        "pri": pri,
        "created": created,
        "completed": completed,
        "projects": projects,
        "contexts": contexts,
        "tags": tags,
        "meta": meta,
    }


def load_items():
    lines = read_lines()
    items = []
    for idx, ln in enumerate(lines, start=1):
        if ln.strip() and not DATE_HEADER_RE.match(ln):
            items.append(parse_item(idx, ln))
    return items, lines


def sort_key(item):
    if item["done"]:
        return (2, "Z", item["id"])
    if item["pri"]:
        return (0, item["pri"], item["id"])
    return (1, "Z", item["id"])


def build_url(path="/", filter_mode="open", query="", limit=None, page=1, extra=None):
    params = []
    if filter_mode and filter_mode != "open":
        params.append("filter=" + quote(filter_mode))
    if query:
        params.append("query=" + quote(query))
    if limit and limit != DEFAULT_LIMIT:
        params.append("limit=" + str(limit))
    if page and page > 1:
        params.append("page=" + str(page))
    if extra:
        params.append(extra)
    return path + ("?" + "&".join(params) if params else "")


def render_highlighted_text(item, current_filter="open", limit=None):
    parts = []
    if item["done"]:
        parts.append("<span class=\"tok-done\">" + html.escape(item["raw"]) + "</span>")
        return "".join(parts)

    if item["pri"]:
        p = item["pri"]
        pcls = "pri-" + (p.lower() if p in ("A", "B", "C") else "other")
        qurl = build_url("/", filter_mode=current_filter, query="(" + p + ")", limit=limit)
        parts.append(
            f"<a class=\"tok-pri {pcls}\" href=\"{html.escape(qurl)}\">({p})</a> "
        )

    if item["created"]:
        esc_created = html.escape(item["created"])
        parts.append(f"<span class=\"tok-date\">{esc_created}</span> ")

    body = item["body"]
    pos = 0
    for m in TOKEN_RE.finditer(body):
        if m.start() > pos:
            parts.append(linkify_urls(body[pos:m.start()]))
        tok = m.group(1)
        if tok.startswith("+"):
            cls = "tok-project"
        elif tok.startswith("@"):
            cls = "tok-context"
        elif tok.startswith("#"):
            cls = "tok-tag"
        else:
            cls = "tok-meta"
        qurl = build_url("/", filter_mode=current_filter, query=tok, limit=limit)
        parts.append(
            f"<a class=\"{cls}\" href=\"{html.escape(qurl)}\">{html.escape(tok)}</a>"
        )
        pos = m.end()
    if pos < len(body):
        parts.append(linkify_urls(body[pos:]))

    return "".join(parts)


def linkify_urls(text):
    out = []
    pos = 0
    for m in URL_RE.finditer(text):
        if m.start() > pos:
            out.append(html.escape(text[pos:m.start()]))
        url = m.group(1)
        esc_url = html.escape(url, quote=True)
        out.append(f"<a class=\"tok-url\" href=\"{esc_url}\" rel=\"noopener noreferrer\">{esc_url}</a>")
        pos = m.end()
    if pos < len(text):
        out.append(html.escape(text[pos:]))
    return "".join(out)


def page_shell(title, crumbs_html, main_html):
    esc_title = html.escape(title)
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>{esc_title}</title>
<link rel="icon" type="image/svg+xml" href="{FAVICON}">
<style>
:root {{
  --bg: #100F0F;
  --bg-alt: #1C1B1A;
  --border: #343331;
  --border-strong: #575653;
  --text: #CECDC3;
  --muted: #878580;
  --faint: #6F6E69;
  --red: #D14D41;
  --orange: #DA702C;
  --yellow: #D0A215;
  --green: #879A39;
  --cyan: #3AA99F;
  --blue: {COLOR_PRIMARY};
  --magenta: #CE5D97;
  --link-underline: #243E57;
}}
@media (prefers-color-scheme: light) {{
  :root {{
    --bg: #FFFCF0;
    --bg-alt: #F2F0E5;
    --border: #E6E4D9;
    --border-strong: #CECDC3;
    --text: #100F0F;
    --muted: #6F6E69;
    --faint: #878580;
    --red: #AF3029;
    --orange: #BC5215;
    --yellow: #AD8301;
    --green: #66800B;
    --cyan: #24837B;
    --blue: #205EA6;
    --magenta: #A02F6F;
    --link-underline: #C6D8E8;
  }}
}}
html {{
  background-color: var(--bg);
  color: var(--text);
  font-size: 16px;
  line-height: 1.5;
}}
@media (min-width: 992px) {{
  html {{ font-size: 17px; }}
}}
html, input, textarea, button {{
  font-family: Menlo, Consolas, Monaco, Liberation Mono, Lucida Console, monospace;
}}
body {{
  margin: 0;
  word-wrap: break-word;
  text-rendering: optimizeLegibility;
}}
@media (max-width: 600px) {{
  body {{ font-size: 0.92em; }}
  .header-crumbs, .main {{ padding-left: 1rem; padding-right: 1rem; }}
}}
a {{ color: var(--blue); text-decoration: none; }}
a:hover {{ text-decoration: underline; }}
a:visited {{ color: var(--blue); }}
:focus {{ outline: 1px solid var(--border); }}
body.using-mouse a:focus, body.using-mouse input:focus, body.using-mouse button:focus {{ outline: none; }}
nav a, nav a:visited, nav a:hover {{ color: var(--text); }}
.header-crumbs {{
  font-size: 1rem;
  line-height: 2;
  margin: 0 auto;
  max-width: 45rem;
  padding: 1.75rem 2rem 0;
  text-align: left;
}}
.header-crumbs strong {{ font-weight: normal; }}
.main {{
  margin: 0 auto;
  max-width: 45rem;
  padding: 0 2rem 2.5rem;
}}
.muted {{ color: var(--faint); }}
.identifier {{ color: var(--blue); }}
#search {{ position: relative; padding-top: 0.75rem; }}
#search-input {{
  background: var(--bg);
  border: none;
  border-bottom: 1px solid var(--border-strong);
  color: var(--text);
  font-size: 1rem;
  padding: 0.5rem 0;
  width: 100%;
}}
#search-input::placeholder {{ color: var(--faint); }}
#search-input:focus {{ outline: 0; border-bottom-color: var(--blue); }}
.facet-bar {{
  color: var(--muted);
  font-size: 0.85rem;
  line-height: 1.9;
  margin: 0.75rem 0 0;
}}
.facet-bar a {{ margin-right: 0.65rem; }}
.facet-bar a.active {{ text-decoration: underline; }}
.item-list {{
  list-style: none;
  margin: 1.25rem 0 0;
  padding: 0;
}}
.item-row {{
  align-items: baseline;
  display: flex;
  gap: 0.55rem;
  padding: 0.28rem 0;
}}
.item-row:hover {{ background: var(--bg-alt); }}
.item-id {{
  color: var(--faint);
  flex: 0 0 auto;
  min-width: 2.3rem;
  text-align: right;
}}
.item-id:hover {{ color: var(--blue); }}
.item-toggle-form {{ flex: 0 0 auto; display: inline; margin: 0; padding: 0; }}
.link-btn {{
  background: none;
  border: none;
  color: var(--faint);
  cursor: pointer;
  font-size: inherit;
  line-height: inherit;
  margin: 0;
  padding: 0;
}}
.link-btn:hover {{ color: var(--blue); text-decoration: underline; }}
.link-btn.primary {{ color: var(--blue); }}
.link-btn.danger:hover {{ color: var(--red); }}
.item-text {{
  flex: 1 1 auto;
  min-width: 0;
  overflow-wrap: anywhere;
}}
.item-actions {{
  color: var(--faint);
  flex: 0 0 auto;
  font-size: 0.85rem;
  opacity: 0.6;
  white-space: nowrap;
}}
.item-row:hover .item-actions, .item-row:focus-within .item-actions {{ opacity: 1; }}
.item-actions a {{ color: var(--faint); }}
.item-actions a:hover {{ color: var(--blue); }}
.tok-done {{ color: var(--faint); text-decoration: line-through; }}
.tok-date {{ color: var(--muted); font-size: 0.92em; }}
.tok-pri {{ font-weight: bold; }}
.pri-a {{ color: var(--red); }}
.pri-b {{ color: var(--yellow); }}
.pri-c {{ color: var(--blue); }}
.pri-other {{ color: var(--green); }}
.tok-project {{ color: var(--blue); }}
.tok-context {{ color: var(--cyan); }}
.tok-tag {{ color: var(--magenta); }}
.tok-meta {{ color: var(--orange); }}
.tok-url {{ color: var(--blue); text-decoration: underline; text-decoration-color: var(--link-underline); }}
.pagination {{
  margin-top: 1.5rem;
}}
textarea {{
  background: var(--bg-alt);
  border: 1px solid var(--border);
  box-sizing: border-box;
  color: var(--text);
  font-size: 0.95rem;
  line-height: 1.5;
  margin: 0.75rem 0;
  outline: none;
  padding: 0.9rem 1rem;
  resize: vertical;
  width: 100%;
}}
textarea:focus {{ border-color: var(--blue); }}
.form-actions {{
  align-items: center;
  display: flex;
  gap: 1.25rem;
  margin-top: 0.5rem;
}}
input[type="submit"], .submit-btn {{
  background: none;
  border: none;
  border-bottom: 1px solid transparent;
  color: var(--blue);
  cursor: pointer;
  font-size: 1rem;
  padding: 0.4rem 0;
}}
input[type="submit"]:hover, .submit-btn:hover {{
  border-bottom-color: var(--blue);
}}
input[type="submit"].danger {{ color: var(--red); }}
input[type="submit"].danger:hover {{ border-bottom-color: var(--red); }}
.checkbox-row {{
  color: var(--muted);
  display: flex;
  align-items: center;
  gap: 0.5rem;
  font-size: 0.88rem;
  margin: 0.25rem 0 0.75rem;
}}
.hint {{ color: var(--faint); font-size: 0.85rem; margin-top: 0.25rem; }}
.detail-box {{
  background: var(--bg-alt);
  border-left: 2px solid var(--blue);
  margin: 1rem 0;
  padding: 0.9rem 1rem;
  overflow-wrap: anywhere;
}}
table.meta-table {{
  border-collapse: collapse;
  margin: 1rem 0;
  width: 100%;
}}
table.meta-table td {{
  border-bottom: 1px solid var(--border);
  padding: 0.4rem 0.5rem 0.4rem 0;
  vertical-align: top;
}}
table.meta-table td.k {{
  color: var(--faint);
  width: 8rem;
}}
.empty-state {{
  color: var(--faint);
  margin-top: 1.5rem;
}}
.flash {{
  color: var(--green);
  font-size: 0.9rem;
  margin: 0.5rem 0 0;
}}
.archive-bar {{
  border-top: 1px solid var(--border);
  margin-top: 1.5rem;
  padding-top: 0.75rem;
  font-size: 0.88rem;
}}
</style>
</head>
<body>
<nav class="header-crumbs"><strong>{crumbs_html}</strong></nav>
<main class="main">
{main_html}
</main>
<script>
document.addEventListener("mousedown", function () {{ document.body.classList.add("using-mouse"); }});
document.addEventListener("keydown", function (e) {{
  document.body.classList.remove("using-mouse");
  var tag = (document.activeElement && document.activeElement.tagName) || "";
  var typing = tag === "INPUT" || tag === "TEXTAREA";
  if (e.key === "/" && !typing) {{
    var s = document.getElementById("search-input");
    if (s) {{ e.preventDefault(); s.focus(); s.select(); }}
  }} else if (e.key === "n" && !typing && !e.ctrlKey && !e.metaKey && !e.altKey) {{
    e.preventDefault();
    window.location.href = "/--add";
  }} else if (e.key === "Escape" && typing) {{
    document.activeElement.blur();
  }}
}});
</script>
</body>
</html>"""


def matches_query(item, query):
    if not query.strip():
        return True
    raw_l = item["raw"].lower()
    for term in query.strip().split():
        if term.lower() not in raw_l:
            return False
    return True


def format_done_line(raw):
    body = strip_bullet(raw)
    body = PRI_RE.sub("", body)
    return f"- x {date.today().isoformat()} {body}"


def format_undo_line(raw):
    body = DONE_RE.sub("", strip_bullet(raw))
    return f"- {body}"


def maybe_prepend_date(line, use_date):
    if not use_date or DONE_RE.match(line):
        return line
    today = date.today().isoformat()
    pm = PRI_RE.match(line)
    if pm:
        rest = line[pm.end():]
        if DATE_RE.match(rest) or re.match(r"^\d{4}-\d{2}-\d{2}$", rest):
            return line
        return f"{pm.group(0)}{today} {rest}"
    if DATE_RE.match(line) or re.match(r"^\d{4}-\d{2}-\d{2}$", line):
        return line
    return f"{today} {line}"


class TodoHandler(BaseHTTPRequestHandler):
    server_version = "todo/" + VERSION

    def log_message(self, fmt, *args):
        pass

    def send_html(self, code, body):
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def send_redirect(self, location):
        self.send_response(302)
        self.send_header("Location", location)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()

    def read_form(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(length).decode("utf-8", errors="replace") if length > 0 else ""
        return parse_qs(raw, keep_blank_values=True)

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query, keep_blank_values=True)

        if path == "/--original":
            data = ("\n".join(read_lines()) + ("\n" if read_lines() else "")).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Disposition", "inline; filename=\"todo.txt\"")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return

        if path == "/--add" or "--add" in qs:
            self.render_add()
            return

        if path == "/--archive":
            self.render_archive_confirm()
            return

        m = re.match(r"^/(\d+)$", path)
        if m:
            item_id = int(m.group(1))
            if "--edit" in qs:
                self.render_edit(item_id)
            elif "--delete" in qs:
                self.render_delete(item_id)
            else:
                self.render_detail(item_id)
            return

        if path == "/" or path == "":
            self.render_list(qs)
            return

        self.send_html(
            404,
            page_shell(
                "todo — not found",
                "<a href=\"/\"><span class=\"muted\">›</span> todo</a> <span class=\"muted\">· 404</span>",
                "<p class=\"empty-state\">Not found. <a href=\"/\">Back to list</a></p>",
            ),
        )

    def do_POST(self):
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query, keep_blank_values=True)
        form = self.read_form()

        if path == "/--add":
            content = form.get("content", [""])[0]
            use_date = form.get("auto_date", ["0"])[0] == "1"
            new_entries = [ln.strip() for ln in content.replace("\r\n", "\n").replace("\r", "\n").split("\n") if ln.strip()]
            if not new_entries:
                self.send_redirect("/--add")
                return
            lines = read_lines()
            for entry in new_entries:
                task_text = add_bullet(maybe_prepend_date(entry, use_date))
                today_s = date.today().isoformat()
                hdr_idx = None
                for i, ln in enumerate(lines):
                    if ln.strip() == today_s:
                        hdr_idx = i
                        break
                if hdr_idx is not None:
                    if DATE_POSITION == "append":
                        ins = hdr_idx + 1
                        while ins < len(lines) and lines[ins].strip() and not DATE_HEADER_RE.match(lines[ins]):
                            ins += 1
                        lines.insert(ins, task_text)
                    else:
                        lines.insert(hdr_idx + 1, task_text)
                elif not any(ln.strip() for ln in lines):
                    lines = [today_s, task_text]
                elif DATE_POSITION == "append":
                    while lines and not lines[-1].strip():
                        lines.pop()
                    lines.extend(["", today_s, task_text])
                else:
                    while lines and not lines[0].strip():
                        lines.pop(0)
                    lines = [today_s, task_text, ""] + lines
            write_lines_atomic(lines)
            self.send_redirect("/")
            return

        if path == "/--archive":
            lines = read_lines()
            keep = []
            archived = []
            for ln in lines:
                if DONE_RE.match(strip_bullet(ln)):
                    archived.append(ln)
                else:
                    keep.append(ln)
            for ln in archived:
                append_done_file(ln)
            write_lines_atomic(keep)
            self.send_redirect("/")
            return

        m = re.match(r"^/(\d+)$", path)
        if m:
            item_id = int(m.group(1))
            ret = form.get("return_to", [""])[0] or "/"
            if not ret.startswith("/") or ret.startswith("//"):
                ret = "/"
            lines = read_lines()
            if item_id < 1 or item_id > len(lines) or not lines[item_id - 1].strip():
                self.send_html(
                    404,
                    page_shell(
                        "todo — not found",
                        "<a href=\"/\"><span class=\"muted\">›</span> todo</a> <span class=\"muted\">· 404</span>",
                        f"<p class=\"empty-state\">Task [{item_id}] not found.</p>",
                    ),
                )
                return

            if "--do" in qs:
                cur = strip_bullet(lines[item_id - 1])
                if not DONE_RE.match(strip_bullet(cur)):
                    done_line = format_done_line(cur)
                    if ARCHIVE_ON_DONE:
                        append_done_file(done_line)
                        del lines[item_id - 1]
                    else:
                        lines[item_id - 1] = done_line
                    write_lines_atomic(lines)
                self.send_redirect(ret)
                return

            if "--undo" in qs:
                cur = strip_bullet(lines[item_id - 1])
                if DONE_RE.match(strip_bullet(cur)):
                    lines[item_id - 1] = format_undo_line(cur)
                    write_lines_atomic(lines)
                self.send_redirect(ret)
                return

            if "--edit" in qs:
                content = form.get("content", [""])[0].replace("\r", " ").replace("\n", " ").strip()
                if content:
                    lines[item_id - 1] = add_bullet(content)
                    write_lines_atomic(lines)
                self.send_redirect(f"/{item_id}")
                return

            if "--delete" in qs:
                del lines[item_id - 1]
                write_lines_atomic(lines)
                self.send_redirect("/")
                return

        self.send_html(
            405,
            page_shell(
                "todo — method not allowed",
                "<a href=\"/\"><span class=\"muted\">›</span> todo</a> <span class=\"muted\">· 405</span>",
                "<p class=\"empty-state\">Unsupported action.</p>",
            ),
        )

    def render_list(self, qs):
        filter_mode = qs.get("filter", ["open"])[0]
        if filter_mode not in ("open", "done", "all"):
            filter_mode = "open"
        query = qs.get("query", qs.get("--query", [""]))[0].strip()
        try:
            limit = int(qs.get("limit", qs.get("--limit", [str(DEFAULT_LIMIT)]))[0])
            if limit < 1:
                limit = DEFAULT_LIMIT
        except ValueError:
            limit = DEFAULT_LIMIT
        try:
            page = int(qs.get("page", qs.get("--page", ["1"]))[0])
            if page < 1:
                page = 1
        except ValueError:
            page = 1

        all_items, _ = load_items()
        open_count = sum(1 for it in all_items if not it["done"])
        done_count = sum(1 for it in all_items if it["done"])

        # Collect facets from open+done in current scope
        scoped = [
            it for it in all_items
            if filter_mode == "all" or (filter_mode == "done" and it["done"]) or (filter_mode == "open" and not it["done"])
        ]
        projects = sorted({p for it in scoped for p in it["projects"]})
        contexts = sorted({c for it in scoped for c in it["contexts"]})
        tags = sorted({t for it in scoped for t in it["tags"]})

        filtered = [it for it in scoped if matches_query(it, query)]
        filtered.sort(key=sort_key)
        total = len(filtered)
        total_pages = max(1, (total + limit - 1) // limit)
        if page > total_pages:
            page = total_pages
        start = (page - 1) * limit
        page_items = filtered[start:start + limit]

        def tab_link(mode, label):
            if mode == filter_mode and not query:
                return f"<span class=\"muted\">{html.escape(label)}</span>"
            u = build_url("/", filter_mode=mode, limit=limit)
            return f"<a href=\"{html.escape(u)}\">{html.escape(label)}</a>"

        open_tab = tab_link("open", f"open ({open_count})")
        done_tab = tab_link("done", f"done ({done_count})")
        all_tab = tab_link("all", "all")
        crumbs = (
            f"<a href=\"/\"><span class=\"muted\">›</span> todo</a>"
            f" <span class=\"muted\">·</span> {open_tab}"
            f" <span class=\"muted\">·</span> {done_tab}"
            f" <span class=\"muted\">·</span> {all_tab}"
            f" <span class=\"muted\">·</span> <a href=\"/--original\" title=\"raw todo.txt\">↓</a>"
            f" <span class=\"muted\">|</span> <a href=\"/--add\" title=\"add task (n)\">+</a>"
        )

        hidden_filter = f"<input type=\"hidden\" name=\"filter\" value=\"{html.escape(filter_mode)}\">" if filter_mode != "open" else ""
        hidden_limit = f"<input type=\"hidden\" name=\"limit\" value=\"{limit}\">" if limit != DEFAULT_LIMIT else ""
        search_html = (
            f"<form id=\"search\" action=\"/\" method=\"get\" accept-charset=\"UTF-8\">"
            f"<input id=\"search-input\" type=\"text\" name=\"query\" autocomplete=\"off\" autocapitalize=\"off\" "
            f"placeholder=\"search (text, +project, @context, #tag, (A))\" value=\"{html.escape(query)}\">"
            f"{hidden_filter}{hidden_limit}"
            f"</form>"
        )

        facet_links = []
        for tok in (projects + contexts + tags)[:16]:
            is_active = tok.lower() in query.lower().split()
            u = build_url("/", filter_mode=filter_mode, query=("" if is_active else tok), limit=limit)
            cls = "active " if is_active else ""
            if tok.startswith("+"):
                cls += "tok-project"
            elif tok.startswith("@"):
                cls += "tok-context"
            else:
                cls += "tok-tag"
            facet_links.append(f"<a class=\"{cls}\" href=\"{html.escape(u)}\">{html.escape(tok)}</a>")
        if query:
            clr_u = build_url("/", filter_mode=filter_mode, limit=limit)
            facet_links.append(f"<a class=\"muted\" href=\"{html.escape(clr_u)}\">[clear]</a>")
        facet_joined = "".join(facet_links)
        facet_html = f"<div class=\"facet-bar\">{facet_joined}</div>" if facet_links else ""

        cur_url = build_url("/", filter_mode=filter_mode, query=query, limit=limit, page=page)
        if not page_items:
            empty_msg = "No matching tasks." if query else (
                "No completed tasks." if filter_mode == "done" else "No open tasks. <a href=\"/--add\">Add one</a>."
            )
            list_html = f"<p class=\"empty-state\">{empty_msg}</p>"
        else:
            rows = []
            for it in page_items:
                iid = it["id"]
                toggle_action = "--undo" if it["done"] else "--do"
                toggle_glyph = "[x]" if it["done"] else "[ ]"
                toggle_title = "mark open" if it["done"] else "mark done"
                text_html = render_highlighted_text(it, current_filter=filter_mode, limit=limit)
                rows.append(
                    f"<li class=\"item-row\">"
                    f"<a class=\"item-id\" href=\"/{iid}\">{iid}</a>"
                    f"<form class=\"item-toggle-form\" method=\"post\" action=\"/{iid}?{toggle_action}\">"
                    f"<input type=\"hidden\" name=\"return_to\" value=\"{html.escape(cur_url)}\">"
                    f"<button class=\"link-btn\" type=\"submit\" title=\"{toggle_title}\">{toggle_glyph}</button>"
                    f"</form>"
                    f"<span class=\"item-text\">{text_html}</span>"
                    f"<span class=\"item-actions\">"
                    f"<a href=\"/{iid}?--edit\">edit</a> <span class=\"muted\">·</span> "
                    f"<a href=\"/{iid}?--delete\" title=\"delete\">-</a>"
                    f"</span>"
                    f"</li>"
                )
            list_html = "<ul class=\"item-list\">\n" + "\n".join(rows) + "\n</ul>"

        pag_html = ""
        if total_pages > 1:
            pag_parts = []
            if page > 1:
                pu = build_url("/", filter_mode=filter_mode, query=query, limit=limit, page=page - 1)
                pag_parts.append(f"<a href=\"{html.escape(pu)}\">‹ prev</a>")
            pag_parts.append(f"<span class=\"muted\">page {page}/{total_pages}</span>")
            if page < total_pages:
                nu = build_url("/", filter_mode=filter_mode, query=query, limit=limit, page=page + 1)
                pag_parts.append(f"<a href=\"{html.escape(nu)}\">next ›</a>")
            pag_html = "<p class=\"pagination\">" + " <span class=\"muted\">·</span> ".join(pag_parts) + "</p>"

        archive_html = ""
        if filter_mode == "done" and done_count > 0:
            archive_html = (
                f"<div class=\"archive-bar\">"
                f"<a href=\"/--archive\">archive {done_count} completed task(s) → {html.escape(os.path.basename(DONE_FILE))}</a>"
                f"</div>"
            )

        body = search_html + facet_html + list_html + pag_html + archive_html
        self.send_html(200, page_shell("todo", crumbs, body))

    def render_add(self):
        crumbs = (
            "<a href=\"/\"><span class=\"muted\">›</span> todo</a>"
            " <span class=\"muted\">· add |</span>"
            " <span class=\"muted\">+</span>"
        )
        checked = " checked" if AUTO_DATE else ""
        body = (
            f"<form method=\"post\" action=\"/--add\" accept-charset=\"UTF-8\">"
            f"<textarea name=\"content\" rows=\"5\" autofocus "
            f"placeholder=\"(A) Call Alice +work @phone #urgent due:{date.today().isoformat()}\"></textarea>"
            f"<label class=\"checkbox-row\">"
            f"<input type=\"checkbox\" name=\"auto_date\" value=\"1\"{checked}>"
            f"<span>prepend creation date ({date.today().isoformat()})</span>"
            f"</label>"
            f"<div class=\"form-actions\">"
            f"<input type=\"submit\" value=\"add\">"
            f"<a class=\"muted\" href=\"/\">cancel</a>"
            f"</div>"
            f"<p class=\"hint\">One task per line. Supports (A-Z), +project, @context, #tag, key:value.</p>"
            f"</form>"
        )
        self.send_html(200, page_shell("todo add", crumbs, body))

    def render_detail(self, item_id):
        lines = read_lines()
        if item_id < 1 or item_id > len(lines) or not lines[item_id - 1].strip():
            self.send_html(
                404,
                page_shell(
                    "todo — not found",
                    "<a href=\"/\"><span class=\"muted\">›</span> todo</a> <span class=\"muted\">· 404</span>",
                    f"<p class=\"empty-state\">Task [{item_id}] not found. <a href=\"/\">Back</a></p>",
                ),
            )
            return
        item = parse_item(item_id, lines[item_id - 1])
        toggle_action = "--undo" if item["done"] else "--do"
        toggle_label = "undo" if item["done"] else "do"
        crumbs = (
            f"<a href=\"/\"><span class=\"muted\">›</span> todo</a>"
            f" <span class=\"muted\">· {item_id}</span>"
            f" <span class=\"muted\">·</span>"
            f" <form class=\"item-toggle-form\" method=\"post\" action=\"/{item_id}?{toggle_action}\">"
            f"<input type=\"hidden\" name=\"return_to\" value=\"/{item_id}\">"
            f"<button class=\"link-btn primary\" type=\"submit\">{toggle_label}</button></form>"
            f" <span class=\"muted\">·</span> <a href=\"/{item_id}?--edit\">edit</a>"
            f" <span class=\"muted\">·</span> <a href=\"/{item_id}?--delete\">-</a>"
            f" <span class=\"muted\">|</span> <a href=\"/--add\">+</a>"
        )
        pri_display = "(" + item["pri"] + ")" if item["pri"] else "—"
        meta_rows = [
            ("status", "done" if item["done"] else "open"),
            ("priority", pri_display),
        ]
        if item["created"]:
            meta_rows.append(("created", item["created"]))
        if item["completed"]:
            meta_rows.append(("completed", item["completed"]))
        if item["projects"]:
            meta_rows.append(("projects", " ".join(item["projects"])))
        if item["contexts"]:
            meta_rows.append(("contexts", " ".join(item["contexts"])))
        if item["tags"]:
            meta_rows.append(("tags", " ".join(item["tags"])))
        if item["meta"]:
            meta_rows.append(("meta", " ".join(item["meta"])))
        meta_rows.append(("line", str(item_id)))

        table_html = "<table class=\"meta-table\">" + "".join(
            f"<tr><td class=\"k\">{html.escape(k)}</td><td>{html.escape(v)}</td></tr>"
            for k, v in meta_rows
        ) + "</table>"
        body = (
            f"<div class=\"detail-box\">{render_highlighted_text(item)}</div>"
            f"{table_html}"
            f"<p><a href=\"/\">‹ back to list</a></p>"
        )
        self.send_html(200, page_shell(f"todo [{item_id}]", crumbs, body))

    def render_edit(self, item_id):
        lines = read_lines()
        if item_id < 1 or item_id > len(lines) or not lines[item_id - 1].strip():
            self.send_html(
                404,
                page_shell(
                    "todo — not found",
                    "<a href=\"/\"><span class=\"muted\">›</span> todo</a> <span class=\"muted\">· 404</span>",
                    f"<p class=\"empty-state\">Task [{item_id}] not found.</p>",
                ),
            )
            return
        cur = strip_bullet(lines[item_id - 1])
        crumbs = (
            f"<a href=\"/\"><span class=\"muted\">›</span> todo</a>"
            f" <span class=\"muted\">·</span> <a href=\"/{item_id}\">{item_id}</a>"
            f" <span class=\"muted\">· editing</span>"
            f" <span class=\"muted\">·</span> <a href=\"/{item_id}?--delete\">-</a>"
            f" <span class=\"muted\">|</span> <a href=\"/--add\">+</a>"
        )
        body = (
            f"<form method=\"post\" action=\"/{item_id}?--edit\" accept-charset=\"UTF-8\">"
            f"<textarea name=\"content\" rows=\"4\" autofocus>{html.escape(cur)}</textarea>"
            f"<div class=\"form-actions\">"
            f"<input type=\"submit\" value=\"save\">"
            f"<a class=\"muted\" href=\"/{item_id}\">cancel</a>"
            f"</div>"
            f"</form>"
        )
        self.send_html(200, page_shell(f"todo edit [{item_id}]", crumbs, body))

    def render_delete(self, item_id):
        lines = read_lines()
        if item_id < 1 or item_id > len(lines) or not lines[item_id - 1].strip():
            self.send_html(
                404,
                page_shell(
                    "todo — not found",
                    "<a href=\"/\"><span class=\"muted\">›</span> todo</a> <span class=\"muted\">· 404</span>",
                    f"<p class=\"empty-state\">Task [{item_id}] not found.</p>",
                ),
            )
            return
        item = parse_item(item_id, lines[item_id - 1])
        crumbs = (
            f"<a href=\"/\"><span class=\"muted\">›</span> todo</a>"
            f" <span class=\"muted\">·</span> <a href=\"/{item_id}\">{item_id}</a>"
            f" <span class=\"muted\">· delete |</span>"
            f" <a href=\"/--add\">+</a>"
        )
        body = (
            f"<p>Delete task [{item_id}]?</p>"
            f"<div class=\"detail-box\">{render_highlighted_text(item)}</div>"
            f"<form method=\"post\" action=\"/{item_id}?--delete\">"
            f"<div class=\"form-actions\">"
            f"<input class=\"danger\" type=\"submit\" value=\"delete\">"
            f"<a class=\"muted\" href=\"/{item_id}\">cancel</a>"
            f"</div>"
            f"</form>"
        )
        self.send_html(200, page_shell(f"todo delete [{item_id}]", crumbs, body))

    def render_archive_confirm(self):
        all_items, _ = load_items()
        done_items = [it for it in all_items if it["done"]]
        crumbs = (
            "<a href=\"/\"><span class=\"muted\">›</span> todo</a>"
            " <span class=\"muted\">· archive |</span>"
            " <a href=\"/--add\">+</a>"
        )
        if not done_items:
            body = "<p class=\"empty-state\">No completed tasks to archive. <a href=\"/\">Back</a></p>"
        else:
            preview = "\n".join(
                "<li><span class=\"tok-done\">" + html.escape(it["raw"]) + "</span></li>"
                for it in done_items[:20]
            )
            body = (
                f"<p>Move {len(done_items)} completed task(s) to <code>{html.escape(DONE_FILE)}</code>?</p>"
                f"<ul class=\"item-list\">{preview}</ul>"
                f"<form method=\"post\" action=\"/--archive\">"
                f"<div class=\"form-actions\">"
                f"<input type=\"submit\" value=\"archive\">"
                f"<a class=\"muted\" href=\"/?filter=done\">cancel</a>"
                f"</div>"
                f"</form>"
            )
        self.send_html(200, page_shell("todo archive", crumbs, body))


class ReusableServer(ThreadingHTTPServer):
    allow_reuse_address = True


def main():
    url = f"http://{HOST}:{PORT}/"
    print(f"todo browse serving {TODO_FILE} at {url}", flush=True)
    if OPEN_GUI:
        import webbrowser
        try:
            webbrowser.open(url)
        except Exception:
            pass
    srv = ReusableServer((HOST, PORT), TodoHandler)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.", flush=True)
    finally:
        srv.server_close()


main()
'

        if test "$print_only" = 1
            printf 'http://%s:%s/\n' "$host" "$port"
            return 0
        end

        env \
            TODO_FILE="$__todo_file" \
            TODO_DONE_FILE="$__todo_done_file" \
            TODO_WEB_HOST="$host" \
            TODO_WEB_PORT="$port" \
            TODO_WEB_LIMIT="$limit" \
            TODO_AUTO_DATE="$__todo_auto_date" \
            TODO_DATE_POSITION="$__todo_date_position" \
            TODO_ARCHIVE_ON_DONE="$__todo_archive_on_done" \
            TODO_COLOR_PRIMARY="$__todo_color_primary" \
            TODO_VERSION="$__todo_version" \
            TODO_OPEN_GUI="$open_gui" \
            python3 -c "$py_script"
    end

    # --- dispatch ----------------------------------------------------------

    if not set -q argv[1]
        __todo_prompt
        return $status
    end

    set -l sub "$argv[1]"
    set -l rest
    if test (count $argv) -ge 2
        set rest $argv[2..-1]
    end

    switch "$sub"
        case add a
            set -l pri ""
            set -l parts
            set -l i 1
            set -l rcount (count $rest)
            while test $i -le $rcount
                set -l arg "$rest[$i]"
                switch "$arg"
                    case -p --priority
                        if test (math "$i + 1") -le $rcount
                            set i (math "$i + 1")
                            set pri (string upper -- "$rest[$i]" | string replace -ra '[()]' '')
                        end
                    case -h --help
                        echo "Usage: todo add [-p A-Z] <task text...>"
                        return 0
                    case '*'
                        set -a parts "$arg"
                end
                set i (math "$i + 1")
            end

            set -l text (string join ' ' -- $parts | string trim)
            if test -z "$text"
                if not isatty stdin
                    read -l text
                    set text (string trim -- "$text")
                else
                    __todo_prompt
                    return $status
                end
            end
            if test -z "$text"
                echo "Nothing to add." >&2
                return 1
            end
            if string match -qr '^!\s*' -- "$text"
                set text (string replace -r '^!\s*' '' -- "$text" | string trim)
                if test -z "$text"
                    echo "Nothing to add." >&2
                    return 1
                end
            else
                if string match -qr '^[A-Z]$' -- "$pri"; and not string match -qr '^\([A-Z]\)\s+' -- "$text"
                    set text "($pri) $text"
                end
                set text (__todo_normalize_dates "$text")
            end
            set -l id (__todo_append_line "$text")
            set -l _c 0
            __todo_use_color stdout; and set _c 1
            echo "Added [$id] "(__todo_style_line "$text" "$_c")

        case ls list
            set -l want_browse 0
            set -l ls_args
            for arg in $rest
                if test "$arg" = -b; or test "$arg" = --browse
                    set want_browse 1
                else
                    set -a ls_args "$arg"
                end
            end
            if test "$want_browse" = 1
                __todo_browse
            else
                __todo_list_render $ls_args
            end

        case show peek s
            set -l id ""
            set -l raw 0
            set -l want_path 0
            set -l color_mode auto
            for arg in $rest
                switch "$arg"
                    case --raw
                        set raw 1
                    case --path
                        set want_path 1
                    case --no-color
                        set color_mode never
                    case '*'
                        if test -z "$id"
                            set id "$arg"
                        end
                end
            end
            if test "$want_path" = 1
                echo "$__todo_file"
                return 0
            end
            if test -z "$id"
                echo "Usage: todo show <id> [--raw] [--path] [--no-color]" >&2
                return 1
            end
            set -l line (__todo_get_line "$id")
            if test $status -ne 0
                echo "Task [$id] not found." >&2
                return 1
            end
            if test "$raw" = 1
                printf '%s\n' "$line"
            else
                set -l use_color 0
                if test "$color_mode" = auto; and __todo_use_color stdout
                    set use_color 1
                end
                printf '[%s] %s\n' "$id" (__todo_style_line "$line" "$use_color")
            end

        case do done
            if test (count $rest) -eq 0
                __todo_list_render --done
                return $status
            end
            set -l rc 0
            for id in $rest
                __todo_mark_done "$id"; or set rc 1
            end
            return $rc

        case undo
            if test (count $rest) -eq 0
                echo "Usage: todo undo <id>..." >&2
                return 1
            end
            set -l rc 0
            for id in $rest
                __todo_mark_undo "$id"; or set rc 1
            end
            return $rc

        case pri priority
            if test (count $rest) -lt 2
                echo "Usage: todo pri <id> <A-Z|->" >&2
                return 1
            end
            __todo_set_priority "$rest[1]" "$rest[2]"

        case edit e
            if test (count $rest) -eq 0
                __todo_ensure_file
                if test -z "$__todo_editor"
                    echo "No editor configured. Set TODO_EDITOR or EDITOR." >&2
                    return 1
                end
                eval "$__todo_editor" (string escape -- "$__todo_file")
                return $status
            end
            set -l id "$rest[1]"
            set -l cur (__todo_get_line "$id")
            if test $status -ne 0
                echo "Task [$id] not found." >&2
                return 1
            end
            if test (count $rest) -ge 2
                set -l new_text (string join ' ' -- $rest[2..-1] | string replace -ra '[\r\n]+' ' ' | string trim)
                if test -z "$new_text"
                    echo "Refusing to replace task with empty text." >&2
                    return 1
                end
                __todo_write_replaced replace "$id" "- "(string replace -r '^[-*]\s+' '' -- "$new_text")
                set -l _c 0
                __todo_use_color stdout; and set _c 1
                echo "Updated [$id]: "(__todo_style_line "$new_text" "$_c")
            else
                if test -z "$__todo_editor"
                    echo "No editor configured. Set TODO_EDITOR or EDITOR." >&2
                    return 1
                end
                set -l tmp (command mktemp)
                printf '%s\n' "$cur" > "$tmp"
                eval "$__todo_editor" (string escape -- "$tmp")
                if test $status -eq 0
                    set -l edited (command head -n 1 -- "$tmp" | string trim)
                    if test -n "$edited"; and test "$edited" != "$cur"
                        __todo_write_replaced replace "$id" "- "(string replace -r '^[-*]\s+' '' -- "$edited")
                        set -l _c 0
                        __todo_use_color stdout; and set _c 1
                        echo "Updated [$id]: "(__todo_style_line "$edited" "$_c")
                    else
                        echo "Unchanged."
                    end
                end
                command rm -f -- "$tmp"
            end

        case delete rm del
            set -l force 0
            set -l ids
            for arg in $rest
                if test "$arg" = -f; or test "$arg" = --force
                    set force 1
                else
                    set -a ids "$arg"
                end
            end
            if test (count $ids) -eq 0
                echo "Usage: todo delete <id>... [-f|--force]" >&2
                return 1
            end
            # Delete in descending ID order so earlier line numbers stay valid
            set -l sorted_ids (printf '%s\n' $ids | command sort -rn)
            set -l rc 0
            for id in $sorted_ids
                set -l line (__todo_get_line "$id")
                if test $status -ne 0
                    echo "Task [$id] not found." >&2
                    set rc 1
                    continue
                end
                if test "$force" = 0; and isatty stdin
                    read -l -P "Delete [$id] $line? [y/N] " confirm
                    if not string match -qir '^y(es)?$' -- "$confirm"
                        echo "Skipped [$id]."
                        continue
                    end
                end
                __todo_write_replaced delete "$id"
                echo "Deleted [$id]: $line"
            end
            return $rc

        case search
            if test (count $rest) -eq 0
                echo "Usage: todo search <query>... [-a|--all|--done|--open]" >&2
                return 1
            end
            if command -sq rg; and test -f "$__todo_file"
                set -l pattern (string join ' ' -- $rest)
                set -l _c 0
                __todo_use_color stdout; and set _c 1
                set -l hits (command rg -n --no-heading --color=never -i -- "$pattern" "$__todo_file" 2>/dev/null)
                if test $status -eq 0; and test (count $hits) -gt 0
                    for h in $hits
                        set -l parts (string split -m 1 ':' -- "$h")
                        set -l lid "$parts[1]"
                        set -l ltxt "$parts[2]"
                        if string match -qr '^[0-9]{4}-[0-9]{2}-[0-9]{2}\s*$' -- "$ltxt"
                            continue
                        end
                        printf '[%s] %s\n' "$lid" (__todo_style_line "$ltxt" "$_c")
                    end
                    return 0
                end
            end
            __todo_list_render --all $rest

        case count
            set -l counts_raw (__todo_counts)
            set -l cparts (string split ' ' -- "$counts_raw")
            set -l mode open
            if set -q rest[1]
                switch "$rest[1]"
                    case --open open
                        set mode open
                    case --done done --closed closed
                        set mode done
                    case -a --all all
                        set mode all
                end
            end
            switch "$mode"
                case open
                    echo "$cparts[1]"
                case done
                    echo "$cparts[2]"
                case all
                    echo "$cparts[3]"
            end

        case archive
            __todo_archive

        case browse b serve
            __todo_browse $rest

        case settings config
            __todo_settings $rest

        case help -h --help
            __todo_cli_help

        case version -v --version
            echo "TODO v$__todo_version"

        case '*'
            # Support nb-style shorthand: `todo 3` shows item 3
            if string match -qr '^[1-9][0-9]*$' -- "$sub"
                set -l line (__todo_get_line "$sub")
                if test $status -eq 0
                    set -l _c 0
                    __todo_use_color stdout; and set _c 1
                    printf '[%s] %s\n' "$sub" (__todo_style_line "$line" "$_c")
                    return 0
                end
            end
            echo "Unknown subcommand: $sub" >&2
            echo "Run 'todo help' for usage." >&2
            return 1
    end
end
