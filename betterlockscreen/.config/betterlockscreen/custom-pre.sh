# Lock 1Password with the screen: its own idle auto-lock doesn't work on plain i3.
# Sourced by betterlockscreen before locking, so never exit or block here.
pgrep -x 1password >/dev/null && 1password --lock >/dev/null 2>&1 &
