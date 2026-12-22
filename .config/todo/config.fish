# todo configuration
# Environment overrides take precedence over these defaults.

if test (uname -s) = Linux; and test "$hostname" = homeNAS
    set -q TODO_FILE; or set -gx TODO_FILE "$HOME/data/obsidian/todo.txt"
    set -q TODO_DONE_FILE; or set -gx TODO_DONE_FILE "$HOME/data/obsidian/archived.txt"
else
    set -q TODO_FILE; or set -gx TODO_FILE "$HOME/Documents/obsidian-canary/todo.txt"
    set -q TODO_DONE_FILE; or set -gx TODO_DONE_FILE "$HOME/Documents/obsidian-canary/archived.txt"
end

set -q TODO_AUTO_DATE; or set -gx TODO_AUTO_DATE 0
set -q TODO_DATE_POSITION; or set -gx TODO_DATE_POSITION prepend
set -q TODO_ARCHIVE_ON_DONE; or set -gx TODO_ARCHIVE_ON_DONE 0
set -q TODO_LATEST_COUNT; or set -gx TODO_LATEST_COUNT 5
set -q TODO_WEB_HOST; or set -gx TODO_WEB_HOST 127.0.0.1
set -q TODO_WEB_PORT; or set -gx TODO_WEB_PORT 6789
set -q TODO_WEB_LIMIT; or set -gx TODO_WEB_LIMIT 30
set -q TODO_COLOR_PRIMARY; or set -gx TODO_COLOR_PRIMARY "#4385BE"
set -q TODO_NO_COLOR; or set -gx TODO_NO_COLOR 0
