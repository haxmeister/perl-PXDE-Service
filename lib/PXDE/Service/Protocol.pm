package PXDE::Service::Protocol;
use v5.36;
use JSON::PP ();
use Exporter 'import';
our @EXPORT_OK = qw(encode_message decode_message valid_request result error_result MAX_FRAME);
use constant MAX_FRAME => 2 * 1024 * 1024;
my $json = JSON::PP->new->utf8->max_depth(32)->max_size(MAX_FRAME);

sub encode_message ($m) {
    die "Message must be an object\n" unless ref($m) eq 'HASH';
    my $bytes = $json->encode($m);
    die "Message too large\n" if length($bytes) > MAX_FRAME;
    return $bytes;
}

sub decode_message ($bytes) {
    die "Invalid message size\n" unless length($bytes) && length($bytes) <= MAX_FRAME;
    my $m = $json->decode($bytes);
    die "Message must be an object\n" unless ref($m) eq 'HASH';
    return $m;
}

sub _scalar ($v) { defined($v) && !ref($v) }

sub valid_request ($m) {
    return 0 unless ref($m) eq 'HASH';
    return 0 unless keys(%$m) == 5;
    return 0 unless _scalar($m->{v}) && $m->{v} eq '1';
    return 0 unless _scalar($m->{type}) && $m->{type} eq 'request';
    return 0 unless _scalar($m->{id}) && $m->{id} =~ /\A[1-9][0-9]{0,9}\z/
        && $m->{id} <= 0x7fffffff;
    return 0 unless _scalar($m->{method})
        && $m->{method} =~ /\A[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)*\z/
        && length($m->{method}) <= 64;
    return ref($m->{args}) eq 'ARRAY' && @{$m->{args}} <= 64;
}

sub result ($id, $value) {
    return { v => 1, type => 'result', id => 0+$id, status => 'ok', value => $value };
}
sub error_result ($id, $code, $message) {
    return { v => 1, type => 'result', id => 0+$id, status => 'error',
        code => $code, error => $message };
}

1;
__END__

=head1 NAME

PXDE::Service::Protocol - Local desktop message format

=head1 DESCRIPTION

Each message starts with four bytes holding its length in network byte
order (big endian). The length counts only the UTF-8 JSON payload.
Linux::Event handles the frame boundaries. The top-level JSON value
must be an object. The limit is 2 MiB per message and 32 levels of JSON.

=head1 MESSAGES

A request has five fields:

 {"v":1,"type":"request","id":1,"method":"ping","args":[]}

The version is 1. IDs are positive decimal integers up to 2147483647.
Clients must not reuse an ID while a request is pending. Method names
use lowercase letters, digits, underscores and optional dot-separated
parts. Arguments are an array of up to 64 items.

A successful reply:

 {"v":1,"type":"result","id":1,"status":"ok","value":{"pong":true}}

An error reply:

 {"v":1,"type":"result","id":1,"status":"error",
  "code":"unknown_method","error":"Unknown method"}

A bad frame, invalid JSON or invalid request closes the connection.
A valid request for an unknown method receives an error reply.

Future notifications will use type C<event> and no request ID.
Subscriptions and a public async client are not part of this checkpoint.

=head1 FUNCTIONS

=head2 encode_message($object), decode_message($bytes)

Convert between a Perl hash and JSON bytes. Throw an exception on failure.
These functions do not add or remove the four-byte frame prefix.

=head2 valid_request($object)

Return true for a valid version 1 request.

=head2 result($id, $value), error_result($id, $code, $message)

Build a reply object.

=head2 MAX_FRAME

Maximum JSON payload size in bytes.

=cut
