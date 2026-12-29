# ``MasthainUI``

Adaptive macOS, iPadOS, and iOS Mastodon interface rendered with ``Loom`` and ``LoomViews``.

## Overview

`MasthainUI` provides a clean, live-connected Mastodon reading, searching, and publishing experience across wide desktop/tablet displays (`NavigationSplitView`) and compact mobile displays (`TabView`):

- Connects live on launch to any Mastodon server (`iosdev.space`, `mastodon.social`, `hachyderm.io`, `swiftdev.space`, `infosec.exchange`, or custom domains) without blocking the render loop.
- Streams real avatars, headers, and media attachments through `Photo.decoded` on background workers while showing instant SIMD BlurHash placeholders from ``MasthainCore/BlurHashSIMD``.
- Supports full conversation thread navigation (`/api/v1/statuses/:id/context`), author profiles (`/api/v1/accounts/:id/statuses`), live server search (`/api/v2/search`), hashtag feeds, and Bearer-token sign-in for Home timelines, Notifications, Bookmarks, and live posting.

## Topics

### Root & Store
- ``MasthainRootView``
- ``MasthainStore``
- ``MasthainDestination``
- ``DetailRoute``
- ``featuredInstances``
