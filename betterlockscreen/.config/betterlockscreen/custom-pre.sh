# Lock 1Password with the screen: its own idle auto-lock doesn't work on plain i3.
# Sourced by betterlockscreen before locking, so never exit or block here.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
pgrep -x 1password >/dev/null && 1password --lock >/dev/null 2>&1 &
