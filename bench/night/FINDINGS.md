# Night bench — findings noted while building it (18 Dec, ~01:40)

Results before 01:40 come from earlier versions of the bench (harness bugs fixed since): the report
should only count runs started at or after 01:40 (`python report.py --since 01:40`).

## Seen in the first runs
- Cookie banners whose button is below the fold (YouTube "Tout accepter"): Holo clicks a spot near the
  top 4 times instead of scrolling the dialog; the repeat guard stops it. Fix to consider: when the named
  element is not where it clicks (words at target ≠ element), scroll the dialog / say so to Holo.
- After two steps without effect, Hover asks Holo to think at "medium" effort: ~20 s per step seen on
  Wikipedia. Conflicts with "stay as fast as now": cap at "low", or think only once, then go back.
- Toggle in a menu (trap/toggle-menu): sometimes clicks the mute icon next to the name repeatedly instead
  of right-clicking; the repeat guard stops it at the 4th.

## To check in Hover itself (Swift)
- ClickGuard compares the live frame *after* the pointer reached the target: a hover effect (button
  colour) could read as "the screen changed" and block a good click. Safer: compare before the move
  (changed since Holo's screenshot?), and after the move only wait for two identical frames (still
  animating?) instead of refusing. The real logs of 17 Dec show only legitimate refusals so far.

## Bench artefacts (not Holo's fault), handled
- Native <select> lists are not drawn in headless screenshots: the bench shows the options in place
  while a select has the focus.
- app-sheet formula parser bug (mine), fixed.
