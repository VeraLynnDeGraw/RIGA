#!/usr/bin/env zsh
# rig-thermal-agent: read-only laptop health board. Type "manual" for help.

SYS=${RIG_SYS:-/sys}
WARN_C=${RIG_TEMP_WARN_C:-85}
CRIT_C=${RIG_TEMP_CRIT_C:-95}
EVERY=${RIG_TEMP_INTERVAL:-10}
[[ $WARN_C == <-> ]] || WARN_C=85
[[ $CRIT_C == <-> ]] || CRIT_C=95
[[ $EVERY == <1-> ]] || EVERY=10
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/rig-thermal-agent
ALERTS=$STATE/alerts.log
mkdir -p $STATE

val() { [[ -r $1 ]] && cat -- $1 2>/dev/null }
line() { print -r -- "--------------------------------------------------------" }
rank() { case $1 in FAULT) print 3;; CHECK) print 2;; UNKNOWN) print 1;; *) print 0;; esac }

add() {  # name, reading, status
  ROWS+=("$(printf '%-13s %-31s %s' $1 $2 $3)")
  (( $(rank $3) > $(rank $OVERALL) )) && OVERALL=$3
}

collect() {
  ROWS=() DETAILS=() OVERALL=OK
  local hw f v name label peak= s b volts cap d st fans=0 bats=0

  for hw in $SYS/class/hwmon/hwmon*(N); do
    name=$(val $hw/name)
    for f in $hw/temp*_input(N); do
      v=$(val $f)
      label=$(val ${f%_input}_label)
      [[ $v == (|-)<-> ]] || { DETAILS+=("$name ${label:-${f:t}}: unreadable"); continue }
      (( v /= 1000 ))
      DETAILS+=("$name ${label:-${f:t}}: $v C")
      [[ -z $peak ]] && peak=$v
      (( v > peak )) && peak=$v
    done
  done
  if [[ -z $peak ]]; then add Temperature "no readings" UNKNOWN
  else
    s=OK
    (( peak >= WARN_C )) && s=CHECK
    (( peak >= CRIT_C )) && s=FAULT
    add Temperature "$peak C (highest)" $s
  fi

  for b in $SYS/class/power_supply/BAT*(N); do
    (( bats++ ))
    volts=$(val $b/voltage_now) cap=$(val $b/capacity) st=$(val $b/status)
    if [[ $volts == <-> ]] && (( volts == 0 )); then
      add ${b:t} "0 V, ${st:-status unknown}" FAULT
    elif [[ $volts != <-> || $cap != <-> ]]; then
      add ${b:t} "incomplete data, ${st:-status unknown}" UNKNOWN
    else
      add ${b:t} "$cap%, $(( volts / 100000 / 10.0 )) V, $st" OK
    fi
  done
  (( bats )) || add Battery "not detected" UNKNOWN

  for f in $SYS/class/hwmon/hwmon*/fan*_input(N); do
    (( fans++ ))
    v=$(val $f)
    label=$(val ${f%_input}_label)
    label=${label:-${${f:t}%_input}}
    if [[ $v != <-> ]]; then add $label "unreadable" UNKNOWN
    elif (( v == 0 )); then add $label "0 RPM" CHECK
    else add $label "$v RPM" OK
    fi
  done
  (( fans )) || add Fans "no readings" UNKNOWN

  for d in $SYS/bus/pci/devices/*(N); do
    [[ $(val $d/vendor) == 0x10de && $(val $d/class) == 0x03* ]] || continue
    add "NVIDIA GPU" "$(val $d/power/runtime_status) (not queried)" INFO
  done
}

board() {
  collect
  print
  printf '%-42s Status: %s\n' "RIG THERMAL AGENT" $OVERALL
  line
  print -rl -- $ROWS
  print -r -- "Read-only: no settings are changed."
  line
  [[ $OVERALL == (FAULT|CHECK) ]] &&
    print -r -- "$(date '+%F %T') $OVERALL | ${(j:; :)ROWS}" >> $ALERTS
}

details() { collect; print -rl -- "" $DETAILS; (( $#DETAILS )) || print "No temperature sensors." }

save() {
  local out=$STATE/report-$(date +%Y%m%d-%H%M%S).txt
  { board; details } > $out && print -r -- "Saved: $out"
}

watch_board() {
  setopt localoptions localtraps
  local stop=0
  trap 'stop=1' INT
  while (( ! stop )); do
    board
    print "Watching every ${EVERY}s. Ctrl+C to go back."
    sleep $EVERY
  done
}

history_view() { [[ -s $ALERTS ]] && tail -n 20 $ALERTS || print "No alerts saved yet." }

chapter() {
  case $1 in
  1) cat <<'EOF'

1. SAFETY FIRST
Stop using the laptop if you see swelling, melted parts, smoke, or
smell something sweet or chemical. Do not run this program first.
If it smokes, hisses or burns: get away and call emergency services.
An OK status does NOT prove the hardware is safe.
EOF
  ;;
  2) cat <<'EOF'

2. QUICK START
Press c for one check. Read the Status at the top right.
Press d for every temperature sensor. Press s to save a report.
Press q to leave.
EOF
  ;;
  3) cat <<'EOF'

3. WARNING LIGHTS (status words)
OK       Reading is inside the limits used here.
UNKNOWN  Data is missing. Never treat this as OK.
CHECK    Look into it: hot, or a fan reads 0 RPM.
FAULT    Critical heat, or the battery reads 0 V. Stop and get help.
INFO     Shown for information, not judged.
The top status is the worst one: FAULT, CHECK, UNKNOWN, then OK.
EOF
  ;;
  4) cat <<'EOF'

4. YOUR GAUGES
Temperature  Highest sensor. CHECK at 85 C, FAULT at 95 C by default.
Battery      Charge, voltage and charging state reported by Linux.
Fans         Speed in RPM. Some fans stop when cool; 0 RPM while warm
             needs a technician. A reading can also be wrong.
NVIDIA GPU   Power state only. It is not queried, to avoid waking it.
             Its temperature shows only if Linux exposes a sensor.
EOF
  ;;
  5) cat <<'EOF'

5. CONTROLS AND COMMANDS
Menu: c check, w watch, d sensors, s save, a alerts, h help, q quit.
Terminal: zsh rig-thermal-agent.zsh [once|watch|details|save|alerts|manual]
'once' exit codes: 0 OK, 1 CHECK, 2 FAULT, 3 UNKNOWN.
EOF
  ;;
  6) cat <<'EOF'

6. SETTINGS
RIG_TEMP_WARN_C     CHECK temperature (default 85)
RIG_TEMP_CRIT_C     FAULT temperature (default 95)
RIG_TEMP_INTERVAL   Seconds between checks in watch (default 10)
Example: RIG_TEMP_INTERVAL=30 zsh rig-thermal-agent.zsh watch
EOF
  ;;
  7) cat <<'EOF'

7. TROUBLESHOOTING
"no readings"      Linux exposes no such sensor here. Status is UNKNOWN.
"incomplete data"  The battery did not report voltage or charge.
Battery 0 V        Shut down, unplug, take it to a technician.
Hot, fans working  Stop heavy programs and keep vents clear.
EOF
  ;;
  8) cat <<'EOF'

8. RECORDS
Reports and alerts are kept in ~/.local/state/rig-thermal-agent/
(or under XDG_STATE_HOME). Alerts are saved on CHECK or FAULT.
Show a technician the report plus what you saw, heard and smelled.
EOF
  ;;
  *) print "No such chapter." ;;
  esac
}

manual() {
  local n
  while true; do
    print "\nOWNER'S MANUAL"
    print "1 Safety  2 Quick start  3 Status words  4 Gauges"
    print "5 Controls  6 Settings  7 Troubleshooting  8 Records"
    read "n?Chapter 1-8, p=print all, b=back: " || break
    case $n in
      p) for n in {1..8}; do chapter $n; done ;;
      b|q) break ;;
      *) chapter $n ;;
    esac
  done
}

menu() {
  local c
  board
  while true; do
    print "[c] Check  [w] Watch  [d] Sensors  [s] Save"
    print "[a] Alerts [h] Help   [q] Quit"
    read "c?Choose: " || break
    case $c in
      c) board ;;
      w) watch_board ;;
      d) details ;;
      s) save ;;
      a) history_view ;;
      h) manual ;;
      q) break ;;
      *) print "Unknown choice. Press h for help." ;;
    esac
  done
}

case ${1:-menu} in
  menu) menu ;;
  once) board; case $OVERALL in CHECK) exit 1;; FAULT) exit 2;; UNKNOWN) exit 3;; esac ;;
  watch) watch_board ;;
  details) details ;;
  save) save ;;
  alerts) history_view ;;
  manual|help) manual ;;
  *) print -u2 "Unknown command: $1. Try: manual"; exit 64 ;;
esac
