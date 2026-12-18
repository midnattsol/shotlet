# The editor's extra tools (sourced by tools/e2e.sh's inner side, with its
# helpers) on a known picture, driven with the virtual keyboard and
# pointer. Monitor 0 is 1600x900 and so is the picture, so it shows at
# 1:1: PIC_BG blue with a white box (200,150)-(700,450) and an orange one
# (900,200)-(1300,600).
#   tools  colour picker, ruler, spotlight, crop, edit FILE, pin, the
#          magnifier, beautify, a file dropped on the editor

PIC_BG=2a5db0 ORANGE=ff8800
# the magnifier's colour label and the "Hold Ctrl to zoom" pill
LABEL_BG=1c1c1e

scenario_tools() {
    IMG=$OUT/picture.png
    cfg_write thumbnail=never
    state_flag editor-hint-shown # (the first-run hint off)
    drv_ready Meta-0
    drv mkpng "$IMG" 1600 900 "$PIC_BG" 200,150,700,450,ffffff 900,200,1300,600,"$ORANGE" ||
        { fail "test picture"; return; }
    drv move 0 800 450
    tools_pencil
    tools_picker
    tools_ruler
    tools_spotlight
    tools_crop
    tools_crop_scrolled
    tools_edit_pin
    tools_loupe_trail
    tools_loupe_keys
    tools_loupe_settings
    tools_loupe_edge
    tools_loupe_hint_once
    tools_beautify
    tools_drop
    drv_stop
}

# First stroke on a fresh pane. Both corners off the diagonal stay white.
tools_pencil() {
    edit_on pencil
    keys p
    approach 0 260 210
    drv down && drv move 0 420 300 && drv sleep 100 && drv move 0 620 400
    sleep 0.3
    shot 0 pencil-live
    check "live pencil leaves the background clear" pixel_near "$OUT/pencil-live.png" 570 240 ffffff
    drv up
    sleep 0.3
    shot 0 pencil
    drv pixel "$OUT/pencil.png" 420 300
    check "pencil draws the stroke" test "${VAL:2:6}" != ffffff
    check "pencil leaves upper corner clear" pixel_near "$OUT/pencil.png" 570 240 ffffff
    check "pencil leaves lower corner clear" pixel_near "$OUT/pencil.png" 310 360 ffffff
    edit_close esc esc esc
}

edit_on() { # edit_on NAME: the picture in the editor, (100,100) 1300x700 selected
    # The clipboard can be ready before the previous editor has faded out.
    # Wait for the window, not the process that keeps serving the clipboard.
    local lock="$XDG_RUNTIME_DIR/shotlet-editor-${WAYLAND_DISPLAY##*/}.lock"
    if [ -e "$lock" ]; then
        flock -w 5 "$lock" true || { fail "previous editor still active"; return 1; }
    fi
    run_shotlet "$1" shot --from "$IMG" --sel 100,100,1300,700
    wait_editor 10
}
# edit_close: Esc closes the editor (or it is stopped)
edit_close() { keys "${@:-esc}"; wait_exit 5 || stop_shotlet; }
darker() { # darker AARRGGBB RRGGBB: every channel lower
    local a=${1:2:6} b=$2 i
    for i in 0 2 4; do [ $((16#${a:$i:2})) -lt $((16#${b:$i:2})) ] || [ $((16#${b:$i:2})) = 0 ] || return 1; done
}

# --- colour picker: I, a click copies #RRGGBB, Shift+click rgb()
tools_picker() {
    edit_on picker
    keys i
    approach 0 1000 400
    click 0 1000 400
    sleep 0.5
    shot 0 picker
    check "colour picker: a click copies the hex value" eq "$(clip_text)" "#FF8800"
    drv key shift down
    approach 0 450 300
    click 0 450 300
    drv key shift up
    sleep 0.5
    check "  ... Shift+click copies rgb()" eq "$(clip_text)" "rgb(255, 255, 255)"
    check "  ... and both land in the log" grep -q "colour picker: copied #FF8800" "$SHOT_LOG"
    edit_close esc esc esc
}

# --- ruler: U, drag across the white box; its ends snap to its edges
tools_ruler() {
    edit_on ruler
    keys u
    approach 0 205 300
    drag 0 205 300 0 450 300 0 696 300
    sleep 0.5
    shot 0 ruler
    check "ruler: measures the white box edge to edge (snapped)" wait_log 3 "ruler: 500.0 px  ·  500 × 0"
    check "  ... and draws it on the picture" find_on 0 "$PEN_RED" 40 100 150 280 750 320
    edit_close esc esc esc
}

# --- spotlight: S, around the orange box; the rest is dimmed in the copy
tools_spotlight() {
    edit_on spotlight
    keys s
    approach 0 900 200
    drag 0 900 200 0 1100 400 0 1300 600
    sleep 0.3
    keys enter
    check "spotlight: the capture copies" clip_is spot 1300x700
    check "  ... the spotlit box keeps its colour" pixel_near "$OUT/spot.png" 1000 300 "$ORANGE"
    drv pixel "$OUT/spot.png" 20 20
    check "  ... everything else is dimmed" darker "$VAL" "$PIC_BG"
}

# --- crop: C, Enter crops to the selection, which is then all of it:
# Enter copies it (the copy before is as large: a pause, not a wait);
# after an undo a click takes the whole picture again
tools_crop() {
    edit_on crop
    keys c enter
    sleep 0.3
    shot 0 cropped
    keys enter
    sleep 1
    check "crop: the picture becomes the selection" clip_is crop 1300x700
    edit_on uncrop
    keys c enter ctrl+z
    sleep 0.3
    click 0 50 50
    sleep 0.3
    keys enter
    check "  ... and undo brings the whole picture back" clip_is uncrop 1600x900
}

# The selected first row is already 1600 pixels into the source. Applying
# that offset twice would put the orange band above the visible area.
tools_crop_scrolled() {
    local script phase
    drv mkpng "$OUT/tall.png" 1200 6000 "$PIC_BG" 0,1600,1200,2400,"$ORANGE" ||
        { fail "tall crop fixture"; return; }
    script="move 880,340;scroll 300;sel 200,24,1200,2400;key c;key enter;dump $OUT/applied.png"
    script+=";key ctrl+z;dump $OUT/undone.png;key ctrl+shift+z;dump $OUT/redone.png;quit"
    SHOT_LOG=$OUT/tall-crop.log
    SHOTLET_EDITOR_SCRIPT="$script" "$BIN" shot --from "$OUT/tall.png" >"$SHOT_LOG" 2>&1 &
    SHOT_PID=$!
    wait_exit 15 || { fail "tall crop timed out"; stop_shotlet; return; }
    check "crop starts at the scrolled row" grep -q 'crop: 1200x2400 at 0,1600' "$SHOT_LOG"
    for phase in applied undone redone; do
        check "crop $phase keeps the band in view" pixel_near "$OUT/$phase.png" 620 500 "$ORANGE"
    done
}

# --- shotlet edit FILE; shotlet pin: the clipboard's image, and none
tools_edit_pin() {
    run_shotlet edit edit "$IMG"
    check "edit FILE opens the picture" wait_log 10 "edit: showing .*picture.png \(1600x900\)"
    sleep 1
    keys enter
    sleep 1 # (the clipboard held a picture as large)
    check "  ... all of it selected: Enter copies it whole" clip_is edit 1600x900
    tools_pin_nothing
    clip_set_png "$OUT/crop.png"
    run_shotlet pin pin
    check "pin with no file pins the clipboard's image" wait_log 10 "pin: showing the clipboard \(1300x700"
    sleep 0.5
    shot 0 pinned
    edit_close
}

# shotlet pin with text on the clipboard: refused (exit 1), saying why
# on stderr and on the screen (owner decision 4)
tools_pin_nothing() {
    clip_set "no picture here"
    run_shotlet pin-nothing pin
    check "pin with no image on the clipboard exits 1" eval 'wait_exit 10 && eq "$RC" 1'
    problem_reported pin-nothing pin "No image on the clipboard" "Copy an image, then pin it"
    check "  ... no pin" no_log "pin: showing" "$OUT/pin-nothing.log"
    check "  ... and the card goes by itself" card_gone
}

# --- the magnifier waits for Ctrl and leaves nothing behind: swept over
# plain blue, then away and resting, neither its white centre frame nor
# a label is anywhere; Ctrl held brings it, letting go takes it away,
# Ctrl+Z (a shortcut) never brings it (right of the pointer's own white
# cross)
lens_at_rest() { find_on 0 ffffff 12 1 1120 600 1280 900; }
# (the mode strip's dark icons sit at the bottom centre, from x 650, y 814)
no_trail() {
    local c
    for c in "$LABEL_BG" ffffff; do
        no_find_on 0 "$c" 12 1 260 520 780 805 && no_find_on 0 "$c" 12 1 260 805 640 880 || return 1
    done
}
tools_loupe_trail() {
    local p
    run_shotlet loupe shot --from "$IMG"
    wait_editor 10
    approach 0 300 600
    for p in 320,610 350,630 390,650 430,680 480,700 530,720 580,740 620,750; do
        drv move 0 "${p%,*}" "${p#*,}" && drv sleep 40
    done
    drv move 0 1100 760 && drv sleep 400
    shot 0 loupe
    check "the magnifier leaves no trail" no_trail
    check "  ... and stays away at rest" eval '! lens_at_rest'
    drv key ctrl down && drv sleep 400
    shot 0 loupe-ctrl
    check "  ... holding Ctrl shows it" lens_at_rest
    drv key ctrl up && drv sleep 300
    check "  ... letting go hides it" eval '! lens_at_rest'
    drv key ctrl down && drv key z && drv sleep 400
    shot 0 loupe-ctrl-z
    check "  ... a shortcut with Ctrl never shows it" eval '! lens_at_rest'
    drv key ctrl up && drv sleep 100
    edit_close
}

# --- the magnifier's keys: over the orange box Alt shows the lens and
# the pixel's colour, C copies it with no lens (not Crop: there is no
# selection), the wheel and - = zoom it, the zoom is remembered
lens_here() { find_on 0 ffffff 12 1 1020 420 1200 600; }
tools_loupe_keys() {
    run_shotlet magnifier shot --from "$IMG"
    wait_editor 10
    approach 0 1000 400
    shot 0 magnifier
    check "magnifier: none by the pointer without Ctrl" eval '! lens_here'
    drv key alt down && drv sleep 200
    shot 0 magnifier-alt
    check "  ... Alt shows it (its white centre frame)" lens_here
    check "  ... with the colour's label" find_on 0 "$LABEL_BG" 12 1 960 420 1240 620
    drv key alt up && drv sleep 300
    keys c
    sleep 0.3
    check "  ... C copies the pixel's colour" eq "$(clip_text)" "#FF8800"
    check "  ... and logs it, not a crop" eval 'wait_log 3 "magnifier: copied #FF8800" && no_log "crop: started" "$SHOT_LOG"'
    drv wheel -1
    check "  ... the wheel zooms in" wait_log 3 "magnifier: zoom 12x"
    keys minus minus
    check "  ... and - out" wait_log 3 "magnifier: zoom 4x"
    edit_close
    check "  ... the zoom is kept for the next capture" cfg_has loupe_zoom=4
}

# loupe=never shows none, Ctrl or not
tools_loupe_settings() {
    cfg_set loupe=never
    run_shotlet magnifier-never shot --from "$IMG"
    wait_editor 10
    approach 0 1000 400
    drv key ctrl down && drv sleep 400
    shot 0 magnifier-never
    check "  ... loupe=never: no magnifier, Ctrl or not" eval '! lens_here'
    drv key ctrl up && drv sleep 100
    edit_close
    cfg_unset loupe
}

# --- the magnifier on an edge: dragging the right edge it stays away
# until Ctrl is held, then shows that edge, the selection's light edge
# line inside it (dimmed blue around: #e8ebf0), clear of the overlay's
# own edges; arrow keys move a new selection whole, then the edge last
# dragged (Shift: 10 px), Ctrl+arrows with the magnifier on it. The
# first edge ever dragged brings a "Hold Ctrl to zoom" pill beside the
# size label (right of it), once
lens_edge() { find_on 0 e8ebf0 24 1 400 560 596 796; }
edge_hint() { find_on 0 "$LABEL_BG" 24 30 392 455 600 494; }
tools_loupe_edge() {
    rm -f "$XDG_STATE_HOME/shotlet/zoom-hint-shown"
    run_shotlet magnifier-edge shot --from "$IMG"
    wait_editor 10
    drag 0 300 500 0 600 800
    keys right
    approach 0 601 650 && drv down
    drv move 0 621 650 && drv sleep 200 && drv move 0 641 650 && drv sleep 300
    shot 0 magnifier-hint
    check "magnifier: the first edge dragged shows the hint" edge_hint
    check "  ... and no lens without Ctrl" eval '! lens_edge'
    drv up && drv sleep 2600
    check "  ... the hint goes after a while" eval '! edge_hint'
    drv move 0 601 650 && drv sleep 150 && drv move 0 641 650 && drv sleep 150 && drv down
    drv move 0 645 652 && drv sleep 120 && drv move 0 641 650 && drv sleep 200
    drv key ctrl down && drv sleep 400
    shot 0 magnifier-edge
    check "  ... holding Ctrl while dragging an edge shows it, the cut drawn inside" lens_edge
    drv key ctrl up && drv sleep 300
    check "  ... gone when Ctrl is let go" eval '! lens_edge'
    drv up && drv sleep 300
    drv key ctrl down && keys right right shift+right && drv sleep 400
    shot 0 magnifier-nudge
    check "  ... Ctrl+arrows nudge it with the magnifier on the edge" lens_edge
    drv key ctrl up && drv sleep 100
    edit_close enter
    check "  ... a selection moves whole, then its edge moves by 1 / 10 px" clip_is edge 352x300
    check "  ... the hint is remembered" test -e "$XDG_STATE_HOME/shotlet/zoom-hint-shown"
}

tools_loupe_hint_once() {
    run_shotlet magnifier-hint-again shot --from "$IMG"
    wait_editor 10
    drag 0 300 500 0 600 800
    approach 0 600 650 && drv down
    drv move 0 620 650 && drv sleep 300
    shot 0 magnifier-hint-again
    check "  ... never again" eval '! edge_hint'
    drv up
    edit_close esc esc
}

# --- beautify is per capture: an old beautify=true is not carried over;
# the panel's pin ("Apply to every capture") keeps it on for new ones
tools_beautify() {
    cfg_write thumbnail=never beautify=true
    edit_on beautify-new
    keys enter
    check "a new capture starts without the beautify frame" clip_is bnew 1300x700
    SHOTLET_EDITOR_SCRIPT="button beautify; button beautify_always; quit" edit_on beautify-pin
    wait_exit 5 || stop_shotlet
    check "  ... the panel's pin stores beautify_always=true" cfg_has beautify_always=true
    edit_on beautify-always
    keys enter
    sleep 1 # (any other size passes: wait for the copy)
    check "  ... and then every new capture starts with it" test "$(clip_png "$OUT/balways.png" && png_size "$OUT/balways.png")" != 1300x700
    cfg_write thumbnail=never
}

# --- a PNG file dragged onto the editor opens in it
tools_drop() {
    require_pygtk || return
    local d
    drv mkpng "$OUT/small.png" 400 300 33aa55 plain
    start_app target --source "$OUT/small.png"
    # start dragging the file, then let the editor come up under it
    approach 0 800 500 && drv down && drv sleep 150
    for d in 4 10 20 40 60; do drv move 0 $((800 + d)) $((500 + d)) && drv sleep 120; done
    app_said 5 "^drag begin" target || echo "  (no drag begin)" >&2
    edit_on drop
    for d in 0 10 20 30; do drv move 0 $((700 + d)) 450 && drv sleep 200; done
    drv up
    check "a PNG file dropped on the editor opens in it" wait_log 5 "drop: opened .*small.png \(400x300\)"
    sleep 0.5
    shot 0 dropped
    keys enter
    check "  ... and copies as itself" clip_is drop 400x300
    kill "$TGT_PID" 2>/dev/null
}
