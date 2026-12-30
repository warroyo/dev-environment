#!/usr/bin/env bash
# demo.sh <what uname should say> [-n]
want=$1; shift
. demo-prelude.sh

scene server "This runs on the server"
pe "uname -s | grep $want"
hold 3
scene wait "Something slow"
pe "sleep 6"
scene done "Finished"
hold 2
