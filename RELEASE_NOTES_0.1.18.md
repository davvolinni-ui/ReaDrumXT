# ReaDrumXT 0.1.18

- Existing kits load faster, especially those with several variations.
- Newly saved kits use less space by omitting steps that still have their default settings.
- Loading a kit restores its saved bank and variation. Switching kits during playback, undoing a load and redoing it now follow the restored selection.
- Slow samples can finish loading. Missing samples get three retries while other pads continue loading.
- ReaDrumXT rejects damaged step lists and empty patterns before replacing the current kit. Failed project updates now display an error and retry a limited number of times.

## Kit compatibility

You can open existing kits directly. **Kits saved with this version require ReaDrumXT 0.1.18 or later.** To keep a copy for older versions, save under a new filename.

## Updating

In REAPER, choose **Extensions → ReaPack → Synchronize packages**, then close and reopen ReaDrumXT.
