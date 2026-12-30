# ``MasthainUI``

Adaptive macOS, iPadOS, and iOS Mastodon interface rendered with ``Loom``, ``LoomViews``, and ``LoomMedia``.

## Overview

`MasthainUI` delivers a rich, live-connected Mastodon reading, media playback, discovery, and publishing experience across wide desktop/tablet displays (`NavigationSplitView`) and compact mobile displays (`TabView`):

- Connects live on launch to any Mastodon server (`iosdev.space`, `mastodon.social`, `hachyderm.io`, `swiftdev.space`, `infosec.exchange`, or custom domains) without blocking the render loop.
- Renders smart aspect-ratio image galleries, multi-frame animated GIF/WebP playback, inline & full-screen `LoomMedia.VideoPlayer` video/GIFV/audio playback, sensitive media guards with one-tap re-hide, and a zoomable/pannable full-screen media lightbox carousel with ALT drawer and direct saving to `~/Downloads`.
- Provides live accent theme presets, `Large`/`Medium`/`Compact` timeline density, vertical thread connector rails, profile Follow/Following controls with `Posts | Replies | Media` 3-column media grid, categorized notifications, 4-option poll composer with character `Gauge`, and floating glass `Toast` feedback.

## Topics

### Root & Store
- ``MasthainRootView``
- ``MasthainStore``
- ``MasthainDestination``
- ``DetailRoute``
- ``featuredInstances``
