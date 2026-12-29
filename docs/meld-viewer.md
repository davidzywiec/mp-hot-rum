# Meld Viewer checks

Select a Hand card during an eligible turn, then choose **View Melds** below the Menu button in the right-hand game status panel. The viewer shows public Melds with their owner and type.
Choose **Back to Game** or press Escape to return to the same selection.
On an eligible turn, **Add Selected** submits the selected card through the
existing Add to Existing Melds action. Server validation still applies.
A pickup or Claim Window offer closes the viewer so its prompt is accessible.

## Manual checks

- On desktop, open and close the viewer with the mouse and keyboard. Check
  Tab navigation, Escape, selection preservation and Add Selected.
- On a landscape phone, check readable cards and labels, vertical scrolling
  through many Melds and wrapping of long Melds, and touch Back to Game.
- With two players, confirm new Melds appear while the viewer is open.
  Check pickup and claim offers, rejected additions, and Game End.

## Automated checks

Run the desktop UI behavior test with
`godot4 --headless --path . res://scenes/test/MeldViewerTest.tscn`.
The mobile Web smoke test also opens and closes the viewer in a phone-sized
browser. See [mobile Web testing](mobile-web.md) for setup.
