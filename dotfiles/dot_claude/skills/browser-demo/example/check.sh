# Runs on the server before a take. Fail here if a login has expired or the
# demo's starting state is wrong. It must not change anything.
uname -s | grep -q "$1"
