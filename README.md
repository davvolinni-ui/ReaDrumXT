# ReaDrumXT

ReaDrumXT is a drum sampler and polymetric step sequencer for REAPER.
It combines integrated sample editing, per-lane sequencing, MIDI groove
support, velocity and timing tools, round-robin playback, multi-output routing,
native REAPER track integration, and editable MIDI export.

## Installation with ReaPack

1. Install [ReaPack](https://reapack.com/) and
   [ReaImGui](https://github.com/cfillion/reaimgui).
2. In REAPER, open **Extensions > ReaPack > Import repositories**.
3. Import:

   `https://raw.githubusercontent.com/davvolinni-ui/ReaDrumXT/main/index.xml`

4. Browse for **ReaDrumXT**, install it, and restart REAPER if requested.
5. Run **ReaDrumXT - Drum Sampler and Polymetric Step Sequencer** from REAPER's
   Action List.

ReaDrumXT requires REAPER and ReaImGui. Optional SWS and JS_ReaScriptAPI features
use guarded fallbacks when those extensions are unavailable.

[What’s new in 0.1.20](RELEASE_NOTES_0.1.20.md)

## Sampler automation

### Recording a performance

1. Right-click a bank button in Sequencer, Wave or Mixer for pad controls. For output, aux or master controls, set the track mode in REAPER. Each track keeps its own REAPER automation mode.
2. Choose **Touch**, start playback and drag a pad knob, mixer fader or mixer pan slider. RDXT creates a missing lane on first movement. Enable and arm any existing disarmed lanes in REAPER.
3. Release the control to return to the existing curve. Stop playback, select **Read** and play the section again to see and hear the result.

**Latch** keeps writing the last value after release until playback stops. **Write** continuously replaces all armed envelopes on that track during playback, even when you switch banks. Switch each recording track back to **Read** after the pass. REAPER’s global automation override takes priority.

Pad controls show the combined value during playback, within the control’s display range. Recording changes the automation offset while keeping the pad's base settings. Gain can be automated from silence to full scale, including when the saved level is zero. Stop playback to edit the base controls directly.

### Editing envelopes

**Shift + right-click** an automatable pad knob, the Decay value, a mixer fader or a mixer pan slider to toggle its envelope. A teal dot indicates an existing envelope even when hidden. Plain right-click still resets the control when editing base values. Transpose and Tune have independent lanes. Pad controls reveal the bank track in the arrange view. Bus and master controls use their track volume and pan lanes.

Sampler bank tracks start hidden. Load a sample, then Shift + right-click its Gain knob to reveal the bank and its lane in REAPER. Look for a name like **Kick - Gain (full) [003]**. Draw points in the arrange view and play the pattern. The number identifies the current pad, including when multiple pads use the same file.

New gain and pan lanes cover the full control travel. Transpose covers −48 to +48 semitones and Tune covers −100 to +100 cents. Zero offset preserves the saved value. Original gain multiplier, pan and pitch lanes still play with their original ranges. New automation adds an offset to that playback, so an older moving envelope still affects the result.

Cutoff, Resonance, Drive, Send A, Send B and Decay lanes add or subtract a percentage of knob travel. Zero preserves the stored setting. Cutoff follows the logarithmic frequency scale and Decay follows the time knob's curve.

- Click the filter label to select LP, HP or BP before listening to Cutoff and Resonance. Step locks take priority over the associated filter or drive automation.
- Record Send A and B from the pad or its mixer strip. Shift + left-click a send to open the AUX chain and add the desired effect. The lanes control the send amounts.
- Enable AHD or ADSR to hear Decay. Either drag the small knob beside the Decay menu or drag the numeric value. Both modes use the same lane. A synchronized decay retains its beat setting.

Pad moves and swaps carry both original and full-range envelopes across banks. Output, aux and master automation stays on the associated track.

## MIDI controller mappings

Open **More > MIDI mapping…** to match your controller pads using note numbers,
individual **Learn** buttons, or **Learn bank**. Save named presets and select
**Use as default** to remember a layout for new projects. Each project retains
its own mapping, so later preset changes do not alter existing sessions.

Pad names can be edited at the top of their right-click context menu.
**More > Auto-name outputs from pads** names output tracks once when selected.

## Grooves

MIDI groove files are discovered recursively from
`REAPER/Data/ReaDrum/Grooves`. Subfolders become browser categories. Groove
files are user content and are not included with ReaDrumXT.

## Platform support

ReaDrumXT is intended for use with REAPER on Windows, macOS, and Linux.
Platform testing is ongoing; the focused checks for 0.1.6 were run on Windows.
If you encounter playback problems, use Settings > Support to create a
diagnostic report and capture playback while the problem occurs.

## License and support

Use is governed by the included [EULA](ReaDrum/EULA.md). Third-party runtime
requirements and acknowledgements are listed in
[Third-Party Notices](ReaDrum/THIRD_PARTY_NOTICES.md).

Support and feedback: [Cockos forum thread](https://forum.cockos.com/showthread.php?t=310870)
