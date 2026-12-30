# Masthain

A Mastodon app for the Mac, iPhone and iPad, made with [Loom](https://github.com/414141x0/loom).

- Home, local, federated and trending timelines, hashtags, bookmarks, conversations, profiles, notifications and search.
- Posts, answers, polls and content warnings. A post that can't be sent stays where you wrote it.
- Pictures, GIFs, videos and sound, side by side in the timeline and over the whole window, with their descriptions.
- Filters for words and accounts, seven colours, and three densities.
- You sign in on the web site of your server. The app never sees your password.

## Run it

It needs macOS 27 and Swift 6.4:

```sh
swift run -c release Masthain
```

It starts on a public server, so there is something to read before you sign in.

## What it doesn't do yet

- It forgets who you are when you quit, and your colours and filters: nothing is kept on the disk.
- It can't upload pictures or edit posts, and it doesn't use the streaming API. You refresh by hand.
- Videos are loaded whole before they play, up to 64 MB.
- When you sign out, the access stays listed under Authorized Apps on your server until you revoke it there.

## How it is made

`MasthainCore` asks servers and reads what they say. `MasthainUI` is the interface, and `Masthain` is the window around it. All it stands on are packages of the same family: [swift-tls](https://github.com/414141x0/swift-tls) for the net, [swift-json](https://github.com/414141x0/swift-json), [swift-cg](https://github.com/414141x0/swift-cg) for pictures and [swift-media](https://github.com/414141x0/swift-media) for films.

Agents can use the app as you do. Try `loom Masthain look` in a terminal while it runs, with `loom` from Loom.

`swift test` runs it against a server that lives in the tests. `Tools/audit.sh` compiles all but the window as Embedded Swift with strict memory safety, and runs that.

## License

MIT
