/// Session-only screen flip (mirror) for the video surface: a TV mounted upside
/// down, a projector behind glass, or someone watching a mirrored feed.
///
/// Applied as a Flutter [Transform] around the platform view, so it works for
/// both engines and never rebuilds the surface.
enum ScreenFlip {
  off('Off'),
  horizontal('Flip horizontally'),
  vertical('Flip vertically'),
  both('Flip both ways');

  const ScreenFlip(this.label);

  final String label;
}

/// Scale factor for the X axis: -1 mirrors horizontally.
double flipScaleX(ScreenFlip flip) =>
    flip == ScreenFlip.horizontal || flip == ScreenFlip.both ? -1.0 : 1.0;

/// Scale factor for the Y axis: -1 mirrors vertically.
double flipScaleY(ScreenFlip flip) =>
    flip == ScreenFlip.vertical || flip == ScreenFlip.both ? -1.0 : 1.0;