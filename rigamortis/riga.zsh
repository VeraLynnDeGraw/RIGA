#!/usr/bin/env zsh
# Rigamortis Revival: laptop health board and owner's guide. Type "manual" for help.

SYS=${RIG_SYS:-/sys}
WARN_C=${RIG_TEMP_WARN_C:-85}
CRIT_C=${RIG_TEMP_CRIT_C:-95}
EVERY=${RIG_TEMP_INTERVAL:-10}
[[ $WARN_C == <-> ]] || WARN_C=85
[[ $CRIT_C == <-> ]] || CRIT_C=95
[[ $EVERY == <1-> ]] || EVERY=10
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/rig-thermal-agent
ALERTS=$STATE/alerts.log
STATS=$STATE/temps.csv
SMI=1  # watch mode sets this to 0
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
  local hw f v name label peak= s b volts cap d st fans=0 bats=0 bad=0

  for hw in $SYS/class/hwmon/hwmon*(N); do
    name=$(val $hw/name)
    for f in $hw/temp*_input(N); do
      v=$(val $f)
      label=$(val ${f%_input}_label)
      [[ $v == (|-)<-> ]] || { DETAILS+=("$name ${label:-${f:t}}: unreadable"); (( bad++ )); continue }
      (( v /= 1000 ))
      DETAILS+=("$name ${label:-${f:t}}: $v C")
      [[ -z $peak ]] && peak=$v
      (( v > peak )) && peak=$v
    done
  done
  PEAK=$peak
  if [[ -z $peak ]]; then add Temperature "no readings" UNKNOWN
  else
    s=OK
    (( peak >= WARN_C )) && s=CHECK
    (( peak >= CRIT_C )) && s=FAULT
    add Temperature "$peak C (highest)" $s
  fi

  (( bad )) && add Sensors "$bad unreadable" UNKNOWN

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
    gpu_row $d
  done
}

gpu_row() {  # query nvidia-smi only if the GPU is already awake
  local st=$(val $1/power/runtime_status) out s=OK
  local -a g
  if [[ $st != active ]]; then add "NVIDIA GPU" "${st:-unknown}, not queried" INFO; return; fi
  if (( ! SMI )); then add "NVIDIA GPU" "active, not queried in watch" INFO; return; fi
  out=$(timeout 5 nvidia-smi -i ${1:t} --query-gpu=temperature.gpu,utilization.gpu,power.draw,fan.speed --format=csv,noheader,nounits 2>/dev/null) ||
    { add "NVIDIA GPU" "nvidia-smi failed" UNKNOWN; return }
  g=("${(@s:, :)out}")
  [[ $g[1] == <-> ]] || { add "GPU temp" "unavailable" UNKNOWN; return }
  (( g[1] >= WARN_C )) && s=CHECK
  (( g[1] >= CRIT_C )) && s=FAULT
  add "GPU temp" "$g[1] C" $s
  [[ $g[2] == <-> ]] && add "GPU load" "$g[2] %" INFO
  [[ $g[3] == <->(|.<->) ]] && add "GPU power" "$g[3] W" INFO
  [[ $g[4] == <-> ]] && add "GPU fan" "$g[4] % (driver)" INFO
}

show_only() { local SMI=1; collect; print; print -rl -- ${(M)ROWS:#*${~1}*}; }

board() {
  collect
  print
  printf '%-42s Status: %s\n' "RIGAMORTIS REVIVAL" $OVERALL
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
  local stop=0 SMI=0
  trap 'stop=1' INT
  while (( ! stop )); do
    board
    print "Watching every ${EVERY}s. Ctrl+C to go back."
    sleep $EVERY
  done
}

history_view() { [[ -s $ALERTS ]] && tail -n 20 $ALERTS || print "No alerts saved yet." }

guard() {  # cooling guard: watches, advises, and can lower the power profile
  setopt localoptions localtraps
  local stop=0 SMI=0 n=0 before= allow=n now
  if (( $+commands[powerprofilesctl] )); then
    read "allow?Switch to power-saver while hot, then restore? [y/N] "
  fi
  trap 'stop=1' INT TERM HUP
  print "Guard running. Ctrl+C to stop. It does not control fans."
  while (( ! stop )); do
    collect
    if [[ -n $PEAK ]]; then
      print "$(date '+%F %T'),$PEAK" >> $STATS
      print "$(date +%T)  $PEAK C  status $OVERALL"
    else
      print "$(date +%T)  temperature UNKNOWN: guard cannot protect"
    fi
    [[ $OVERALL == FAULT ]] && print "FAULT: save your work, shut down, get help."
    if [[ -n $PEAK ]] && (( PEAK >= WARN_C )); then
      print "HOT. Close heavy programs. Busiest now:"
      ps -eo pid,comm,pcpu --sort=-pcpu | head -n 6
      if [[ $allow == [yY] && -z $before ]]; then
        now=$(powerprofilesctl get 2>/dev/null)
        if [[ -n $now ]] && powerprofilesctl set power-saver; then
          before=$now; print "Profile set to power-saver."
        fi
      fi
    elif [[ -n $before && -n $PEAK ]] && (( PEAK < WARN_C - 5 )); then
      powerprofilesctl set $before && print "Profile restored to $before." && before=
    fi
    (( ++n == ${RIG_GUARD_ROUNDS:-0} )) && break
    (( stop )) || sleep $EVERY
  done
  [[ -n $before ]] && powerprofilesctl set $before && print "Profile restored to $before."
}

stats() {
  [[ -s $STATS ]] || { print "No stats yet. Run the guard first."; return }
  awk -F, -v w=$WARN_C '{t=$2+0; if(NR==1||t<lo)lo=t; if(NR==1||t>hi)hi=t; sum+=t; if(t>=w)hot++}
    END {printf "Samples %d\nLowest  %.1f C\nAverage %.1f C\nHighest %.1f C\nHot     %d samples\n", NR, lo, sum/NR, hi, hot}' $STATS
}

storage() {  # read-only: never formats, mounts or repairs
  print "\nDrives and cards (RM=1 means removable):"
  lsblk -o NAME,RM,SIZE,FSTYPE,MOUNTPOINTS 2>/dev/null || print "lsblk unavailable."
  print "\nSpace used:"; df -h -x tmpfs -x devtmpfs 2>/dev/null
  print "\nRecent card or disk errors (none found is not proof of health):"
  journalctl -k -b --no-pager 2>/dev/null | grep -iE 'I/O error|(mmc|nvme|sd[a-z]).*(error|fail)' | tail -n 10
}

coding() {
  local t ans name
  print "\nREADY TO CODE CHECKLIST"
  for t in zsh git python3 ssh nano; do
    if (( $+commands[$t] )); then print "  [ok]      $t"; else print "  [missing] $t"; fi
  done
  print "Arch install: sudo pacman -S --needed zsh git python openssh nano"
  print "Name and email for commits: git config --global user.name / user.email"
  read "name?New project name (Enter to skip): " || return
  [[ -z $name ]] && return
  [[ $name == [A-Za-z0-9_-]## ]] || { print "Use letters, numbers, - or _ only."; return }
  [[ -e $HOME/Projects/$name ]] && { print "Already exists; nothing changed."; return }
  mkdir -p $HOME/Projects/$name && python3 -m venv $HOME/Projects/$name/.venv &&
    print "Created. Next: cd ~/Projects/$name && source .venv/bin/activate"
}

code_for() { case $1 in CHECK) return 1;; FAULT) return 2;; UNKNOWN) return 3;; esac; return 0 }

target() {  # one labeled part of the health check
  collect
  local -a hit
  local r
  hit=(${(M)ROWS:#*${~1}*})
  OVERALL=OK
  for r in $hit; do (( $(rank ${r##* }) > $(rank $OVERALL) )) && OVERALL=${r##* }; done
  (( $#hit )) || { print "No $2 readings. Status: UNKNOWN"; return 3 }
  print -rl -- $hit
  print "Status: $OVERALL"
  code_for $OVERALL
}

audit() {
  local out=$STATE/audit-$(date +%Y%m%d-%H%M%S).txt
  { board
    print "\n== ALL TEMPERATURE SENSORS =="; print -rl -- $DETAILS
    print "\n== STATS =="; stats
    print "\n== CARDS AND DRIVES =="; storage
    print "\n== ALERT HISTORY =="; history_view
  } > $out
  cat $out
  print "\nAudit saved: $out"
  code_for $OVERALL
}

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
NVIDIA GPU   If already awake: temperature, load, power and fan from
             nvidia-smi (when supported). A sleeping GPU is left alone,
             and watch mode never queries it.
EOF
  ;;
  5) cat <<'EOF'

5. CONTROLS AND COMMANDS
Menu: c check, w watch, d sensors, f fans, g GPU, s save,
a alerts, h help, q quit,
o guard, t stats, m cards/drives, r ready to code.
Terminal: zsh riga.zsh [guard|stats|storage|code|once|watch|details|save|alerts|manual]
'once' exit codes: 0 OK, 1 CHECK, 2 FAULT, 3 UNKNOWN.
EOF
  ;;
  6) cat <<'EOF'

6. SETTINGS
RIG_TEMP_WARN_C     CHECK temperature (default 85)
RIG_TEMP_CRIT_C     FAULT temperature (default 95)
RIG_TEMP_INTERVAL   Seconds between checks in watch (default 10)
Example: RIG_TEMP_INTERVAL=30 zsh riga.zsh guard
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
  9) cat <<'EOF'

9. COOLING GUARD AND STATS
The guard checks temperature, warns when hot and lists busy programs.
With your yes, it selects power-saver while hot and restores it after.
It never kills programs or controls fans, and cannot fix a bad battery.
Stats summarize the samples the guard has saved.
EOF
  ;;
  10) cat <<'EOF'

10. MEMORY CARDS AND DRIVES
Shows drives, space and recent kernel errors. It changes nothing.
If a card has errors, stop writing to it and copy your files off.
Do not format a card that holds files you need.
EOF
  ;;
  11) cat <<'EOF'

11. GETTING READY TO CODE
Checks for basic tools and shows how to install them. It can make a
new folder in ~/Projects with its own Python environment (.venv).
EOF
  ;;
  12) cat <<'EOF'

12. COMMAND INDEX
Run from the folder that holds the program:  zsh riga.zsh COMMAND

KEY  COMMAND   WHAT IT DOES                        WRITES OR CHANGES
(none) menu    Open the menu board (default)       alert log*
c    once      One health check                    alert log*
w    watch     Repeat checks; Ctrl+C returns       alert log*
d    details   Every temperature sensor            nothing
f    (menu)    Fan readings                        nothing
g    (menu)    NVIDIA GPU readings                 nothing
o    guard     Cooling guard; Ctrl+C stops         stats; power profile if yes
t    stats     Summary of guard temperatures       nothing
m    storage   Drives, space, recent errors        nothing
r    code      Coding checklist and new project    ~/Projects if you name one
s    save      Save a report                       report file, alert log*
a    alerts    Last 20 saved alerts                nothing
h    manual    This manual (also: help)            nothing
q    (menu)    Quit                                nothing

* Only when the status is CHECK or FAULT.

IN THE MANUAL: 1-12 open a chapter, p prints all, b goes back.
EXIT CODES (once): 0 OK, 1 CHECK, 2 FAULT, 3 UNKNOWN, 64 bad command.

RIGA COMMANDS (after installing the riga link):
riga audit     Everything, saved to a file
riga temp      Temperature only
riga battery   Battery only
riga fans      Fans only
riga gpu       GPU only
riga stats     Guard temperature summary
riga storage   Cards and drives
riga alerts    Alert history
riga manual    This manual
audit, temp, battery, fans and gpu use the same exit codes as once.

CHAPTERS: 1 Safety, 2 Quick start, 3 Status words, 4 Gauges,
5 Controls, 6 Settings, 7 Troubleshooting, 8 Records,
9 Cooling guard, 10 Cards and drives, 11 Ready to code,
12 Command index.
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
    print "9 Cooling guard  10 Cards and drives  11 Ready to code"
    print "12 COMMAND INDEX"
    read "n?Chapter 1-12, p=print all, b=back: " || break
    case $n in
      p) for n in {1..12}; do chapter $n; done ;;
      b|q) break ;;
      *) chapter $n ;;
    esac
  done
}

menu() {
  local c
  board
  while true; do
    print "[c] Check  [w] Watch  [d] Sensors  [f] Fans  [g] GPU"
    print "[s] Save   [a] Alerts [h] Help     [q] Quit"
    print "[o] Cooling guard  [t] Stats  [m] Cards/drives  [r] Ready to code"
    read "c?Choose: " || break
    case $c in
      c) board ;;
      w) watch_board ;;
      d) details ;;
      f) show_only "(#i)fan" ;;
      g) show_only "GPU" ;;
      s) save ;;
      a) history_view ;;
      o) guard ;;
      t) stats ;;
      m) storage ;;
      r) coding ;;
      h) manual ;;
      q) break ;;
      *) print "Unknown choice. Press h for help." ;;
    esac
  done
}

setopt extendedglob
case ${1:-menu} in
  menu) menu ;;
  once) board; case $OVERALL in CHECK) exit 1;; FAULT) exit 2;; UNKNOWN) exit 3;; esac ;;
  watch) watch_board ;;
  details) details ;;
  save) save ;;
  alerts) history_view ;;
  manual|help) manual ;;
  guard) guard ;;
  stats) stats ;;
  storage) storage ;;
  code) coding ;;
  audit) audit ;;
  temp) target "(Temperature|Sensors|GPU temp)" temperature ;;
  battery) target "(BAT|Battery)" battery ;;
  fans) target "(#i)fan" fan ;;
  gpu) target "GPU" GPU ;;
  *) print -u2 "Unknown command: $1. Try: manual"; exit 64 ;;
esac
