# PXDE::Service

PXDE::Service is a shared desktop service for PXDE. It runs as the desktop user
and helps desktop programs share work. It uses Linux::Event and a local Unix
socket. No X11 server or graphical library is needed for this checkpoint.

## Build and test

You need Linux, Perl 5.36 or newer, Linux::Event 0.120 or newer, and PXDE::DesktopEntry 0.001 or newer.

```sh
perl Makefile.PL
make
make test
```

Run the tests as a normal user, not root. The socket tests use private temporary
directories. They do not touch your desktop session.

## Start the service

```sh
perl -Mblib bin/pxde-service
```

The service runs in the foreground. Press Ctrl+C to stop it, or send SIGTERM.
It listens at `$XDG_RUNTIME_DIR/pxde-service.sock`. The runtime directory must
already exist, belong to you, and have mode 0700. Use `--runtime-dir DIR` for
an isolated test. Do not start the service with sudo.

The socket has mode 0600. The service checks each client's Linux user ID.
It accepts at most 32 clients. A lock prevents a second service from using
the same endpoint. The lock file stays in the runtime directory; this is
normal. A socket left by a crash is removed only when a connection attempt
shows it is no longer listening.

## Protocol

A four-byte unsigned big-endian length comes before each UTF-8 JSON object.
The maximum payload is 2 MiB. The service closes a connection if the frame
or request is invalid, or if output builds up past the queue watermark.

The first request is:

```json
{"v":1,"type":"request","id":1,"method":"ping","args":[]}
```

The reply has the same ID:

```json
{"v":1,"type":"result","id":1,"status":"ok","value":{"pong":true,"version":"0.001"}}
```

Unknown methods and bad arguments return an error reply. The client supports request timers and event subscriptions.

## Connect from an application

```perl
use v5.36;
use Linux::Event::Loop;
use PXDE::Service::Client;

my $loop = Linux::Event::Loop->new;
my $client = PXDE::Service::Client->new(
    loop => $loop,
    on_ready => sub ($c) {
        $c->ping(sub ($c, $reply) {
            say $reply->{status};
            $c->close;
        });
    },
    on_close => sub ($c) { $loop->stop },
);
$loop->run if $client->state eq 'connecting' || $client->state eq 'ready';
```

Run the service first. The client connects and sends requests without
waiting for the replies. You can send up to 64 requests at once.
The default timeout is 10 seconds per request. A lost connection or
timeout reports unknown results for all unanswered requests. Do not
automatically retry them; they may have already taken effect.

Use `$client->subscribe('service.status')` to receive events through
`on_event`. A subscription starts when the server processes the request.
The server can publish events using `$server->publish('service.status', $value)`.
This topic is for testing the subscription system; real desktop events
will be added in later milestones. Clients cannot publish events.
Subscriptions end when the connection closes.

## Shared applications

The service loads the desktop-entry catalog at startup and keeps a
sorted list of visible applications in memory. One set of file watches
keeps it up to date. Searches and category requests do not read desktop
files again.

Subscribe to `applications.changed` before requesting the first list.
Use these client methods when the connection is ready:

```perl
$client->subscribe('applications.changed');
$client->applications('', '', 0, 256, sub ($c, $reply) {
    return unless $reply->{status} eq 'ok';
    say $_->{name} for @{$reply->{value}{applications}};
});
$client->categories;
```

The list arguments are search text, category ID, offset and page size.
Use empty strings for all applications and all categories. The default
page size is 256. A list reply has applications, total, offset, revision
and live. Each record includes its desktop ID, name, description,
icon name, categories, menu groups, keywords and terminal flag.

For larger lists, request the next offset until you reach total. If
the revision changes between pages, start again at zero. Change events
include added, removed and updated IDs and a new revision. A reset
event means reload the list. If live is false, the catalog is no longer
being watched; its last known list may be stale.

## What comes next

The service already keeps one application catalog and set of file watchers.
Next it will add a shared icon cache. It will also own one PXDE::X11 client per desktop service instead of
one per panel or launcher. That client will still run its X11 worker in a
separate process, so a blocked X11 request cannot stop the main service loop.

This is an early development checkpoint, not a desktop session manager.
It is not yet connected to the launcher or panel.

## License

MIT. See LICENSE.
