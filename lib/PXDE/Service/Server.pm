package PXDE::Service::Server;
use v5.36;
use Linux::Event 0.120;
use Linux::Event::IO::Sock::Listener;
use Scalar::Util qw(weaken refaddr);
use JSON::PP ();
use PXDE::Service ();
use PXDE::Service::IPC;
use PXDE::Service::Endpoint qw(socket_path acquire_lock peer_uid);
use PXDE::Service::Protocol qw(decode_message valid_request result error_result);

sub new ($class, %args) {
    die "Linux is required\n" unless $^O eq 'linux';
    my $loop = delete($args{loop}) // die "loop is required\n";
    my $path = socket_path(delete $args{runtime_dir});
    die "Unknown option: $_\n" for keys %args;
    my $lock = acquire_lock($path);
    my $self = bless { path => $path, lock => $lock, clients => {}, owner => $$ }, $class;
    my $weak = $self;
    weaken($weak);
    $self->{listener} = Linux::Event::IO::Sock::Listener->new(
        loop => $loop, unix => $path, permissions => 0600, unlink_on_close => 1,
        on_accept => sub ($listener, $s) {
            my $uid = peer_uid($s->fh);
            if (!$weak || !defined($uid) || $uid != $< || keys(%{$weak->{clients}}) >= 32) {
                $s->close;
                return;
            }
            $weak->{clients}{refaddr($s)} = $s;
        },
        on_error => sub ($listener, $error) { warn "Service listener: $error\n" },
        stream => {
            class => 'PXDE::Service::IPC',
            on_message => sub ($s, $bytes) {
                if ($weak) { $weak->_message($s, $bytes) }
                else { $s->close }
            },
            on_eof => sub ($s) { $s->close },
            on_error => sub ($s, $error) { $s->close },
            on_close => sub ($s) { delete $weak->{clients}{refaddr($s)} if $weak },
        },
    );
    return $self;
}

sub path ($self) { $self->{path} }
sub client_count ($self) { scalar keys %{$self->{clients}} }

sub _message ($self, $s, $bytes) {
    return $s->close unless exists $self->{clients}{refaddr($s)};
    my $m = eval { decode_message($bytes) };
    return $s->close unless $m && valid_request($m);
    my $reply;
    if ($m->{method} eq 'ping') {
        $reply = @{$m->{args}}
            ? error_result($m->{id}, 'invalid_args', 'ping takes no arguments')
            : result($m->{id}, { pong => JSON::PP::true, version => $PXDE::Service::VERSION });
    } else {
        $reply = error_result($m->{id}, 'unknown_method', 'Unknown method');
    }
    # The frame is accepted even when send returns false at the high
    # watermark. Disconnect slow clients rather than grow the queue.
    my $ok = eval { $s->send_message($reply) };
    $s->close unless $ok;
}

sub close ($self) {
    return unless $$ == $self->{owner};
    if (my $listener = delete $self->{listener}) { $listener->close }
    my $clients = $self->{clients};
    $self->{clients} = {};
    $_->close for values %$clients;
    delete $self->{lock};
    return;
}

sub CLONE_SKIP { 1 }
sub DESTROY ($self) {
    local $@;
    eval { $self->close };
}

1;
__END__

=head1 NAME

PXDE::Service::Server - Headless local desktop service

=head1 SYNOPSIS

 use Linux::Event::Loop;
 use PXDE::Service::Server;
 my $loop = Linux::Event::Loop->new;
 my $server = PXDE::Service::Server->new(loop => $loop);
 $loop->run;
 $server->close;

=head1 DESCRIPTION

The server accepts local clients from the same user. It uses a Unix
socket in a private runtime directory. It does not run as root.

The first checkpoint supports the C<ping> request only. Up to 32 clients
may connect at once. Bad messages and clients with full output queues
are disconnected. Idle connections are allowed.

=head1 METHODS

=head2 new(loop => $loop, runtime_dir => $dir)

Start listening. The loop belongs to the caller. The optional directory
defaults to C<XDG_RUNTIME_DIR>. Startup fails if another service owns
the endpoint or the directory is unsafe.

=head2 path

Return the Unix socket path.

=head2 client_count

Return the number of accepted clients.

=head2 close

Stop listening, close clients and release the lock. This does not stop
the caller's loop. Safe to call more than once.

=cut
