#!/bin/sh
# End-to-end check in real apps. Calls the model (costs a few cents). Screens sent to the model: Clock, Calculator, Maps prompt only.
cd "$(dirname "$0")/.."
S='!settings;!ai open Clock and start the stopwatch;!sleep 2;!ai stop the stopwatch;!sleep 2;!ai open Calculator and work out 12 times 7, tell me the result;!sleep 2;!ai open Maps and search for coffee;!sleep 2;press home'
./app/run_script.sh "$S" ${1:-150}
