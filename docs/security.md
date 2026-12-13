# Security

## Local control socket

The CLI talks to the running app over a Unix domain socket at:

```text
~/Library/Application Support/Monorama/control.sock
```

Controls:

- The containing directory is set to `0700`.
- The socket is set to `0600`.
- The server checks the peer user ID with `getpeereid` and rejects other users.
- Requests are limited to 64 KiB and have a 5-second read timeout.
- Activation requests wait at most 60 seconds for a response.
- Only the app applies layouts or writes monitor inputs. The CLI sends requests only.
- The socket is local only; there is no TCP listener.

This is a user boundary, not a privilege boundary. A process running as the same
user can connect, read the profile names, or invoke the installed CLI.

## Why the socket is not restricted to the Monorama binary

Requiring the peer to be the `monorama` executable was considered. The server
could get the peer PID with `LOCAL_PEERPID`, resolve its code with `SecCode`, and
validate a code-signing requirement.

That would not add a meaningful security boundary in the current build:

- The app and CLI are ad-hoc signed and have no Team ID.
- A same-user process can ad-hoc sign another executable with the same
  identifier.
- A same-user process can simply run the installed `monorama` CLI.
- A token in a `0600` file or Keychain is also readable or usable by that user.

The socket permissions and peer UID check are therefore the real control. A
code-signature check would look like authentication while still allowing the
same user to invoke the CLI.

If the project later ships a Developer ID-signed build, an XPC service or a peer
code-signing requirement can be added as defense in depth. It would still not
protect against another process running as the same user.
