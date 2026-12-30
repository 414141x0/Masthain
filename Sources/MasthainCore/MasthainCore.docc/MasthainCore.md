# ``MasthainCore``

What a Mastodon server says, and how to ask it.

## Overview

```swift
let client = MastodonClient(SessionCredentials(instance: "mastodon.social"))
let page = try client.posts(.timeline(.trending))
let older = try client.posts(.timeline(.trending), next: page.next)
```

Everything waits for the answer, so call it from a task that isn't the interface's. What goes wrong is a ``MasthainError``, whose ``MasthainError/message`` is for people.

A client asks over the net, always encrypted. In a test, give it a ``MastodonClient/Transport`` of your own.

## Topics

### Asking
- ``MastodonClient``
- ``MastodonRequest``
- ``SessionCredentials``
- ``Feed``
- ``Page``
- ``MasthainError``

### Posts and people
- ``MastodonStatus``
- ``MastodonAccount``
- ``MastodonAttachment``
- ``MastodonNotification``
- ``PostDraft``
- ``StatusFilter``

### Text and pictures
- ``HTMLToRichText``
- ``BlurHash``
- ``RelativeTime``
