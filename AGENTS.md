# SE-NAV V1

Flutter-only Android navigation. WALK uses Flutter Camera, a 2D directional
overlay and Mini Map. DRIVE uses Google Maps, session-based maneuvers, reroute,
arrival and on-device Thai TTS. Normal WALK explicitly selects 2D mode.

- Inspect current source before editing; preserve existing navigation behavior.
- Keep Firebase Core/App Check and Routes proxy verification enabled.
- Never commit local.properties, google-services.json, debug.local.json,
  credentials, debug secrets, location recordings or academic reports.
- Standalone native Outdoor ARCore and developer localization code are retained
  for future work; they are not normal V1 navigation features.
- Unity integration has been removed. Do not restore its exports or dependencies.
- Run analyze/tests and an appropriately configured Android debug build.
- See README.md and docs/configuration.md for setup and limitations.
