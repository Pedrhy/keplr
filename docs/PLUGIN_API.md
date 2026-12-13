# Keplr Plugin API Specification

Keplr plugins reside in `<AppData>/Keplr/plugins/<plugin-id>/` (or `./data/plugins/<plugin-id>/` in portable mode) and declare a `manifest.json`.

## Manifest Schema

```json
{
  "id": "com.example.myplugin",
  "name": "My Extension",
  "version": "1.0.0",
  "minAppVersion": "1.0.0",
  "author": "Author Name",
  "description": "What the plugin provides",
  "category": "themes | subtitles | iptv | epg | metadata | visualizers | filters | streaming",
  "permissions": ["ui.theme"],
  "dependencies": [
    { "id": "keplr.core.base", "minVersion": "1.0.0" }
  ],
  "defaultConfig": {},
  "themePayload": {}
}
```

## Security & Permission Model

- **Least Privilege**: Newly discovered third-party plugins start **disabled** with **zero granted permissions**.
- **Explicit Consent**: Users grant or revoke individual capabilities (`ui.theme`, `player.read`, `playlist.read`, `network.http`, `subtitles.provide`, `epg.provide`) in the **Plugin Manager** view.
- **Error Isolation**: Plugin activation errors are caught and surfaced in `lastError` without interrupting media playback or crashing the host process.
- **SemVer & Dependency Validation**: `minAppVersion` and `dependencies` are verified prior to activation.
