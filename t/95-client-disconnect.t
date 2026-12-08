use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use IO::Socket::UNIX;
use Socket qw(SOCK_STREAM SHUT_RD);
use POSIX qw(WNOHANG);
use Time::HiRes qw(time sleep);
use Linux::Event::Loop;
use PXDE::Service::Client;
use PXDE::Service::Protocol qw(encode_message);
plan skip_all => 'service refuses root' if !$< || !$>;

my $dir = tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
make_path("$dir/data/applications","$dir/home");
local $ENV{XDG_DATA_HOME} = "$dir/data";
local $ENV{XDG_DATA_DIRS} = "$dir/data";
local $ENV{HOME} = "$dir/home";
local $ENV{XDG_RUNTIME_DIR} = $dir;
my $path = "$dir/pxde-service.sock";
my $pid = fork;
die "fork: $!" unless defined $pid;
if (!$pid) {
    # Exercise the executable with the usual SIGPIPE disposition, even
    # if the surrounding test harness ignores this signal.
    $SIG{PIPE} = 'DEFAULT';
    open STDOUT, '>', "$dir/service.log" or POSIX::_exit(125);
    open STDERR, '>&', \*STDOUT or POSIX::_exit(125);
    exec $^X, (map {'-I'.$_} grep {!ref} @INC),
        'bin/pxde-service', '--no-x11', '--runtime-dir', $dir or POSIX::_exit(126);
}
my $owner = $$;
my $status;
sub alive () {
    return 0 if !defined $pid;
    my $r = waitpid($pid,WNOHANG);
    if ($r != 0) { $status = $?; undef $pid; return 0 }
    return 1;
}
END {
    if (defined($owner) && $$ == $owner && alive()) {
        kill 'TERM',$pid;
        my $end = time + 3;
        while (alive() && time < $end) { sleep 0.02 }
        if (defined $pid) { kill 'KILL',$pid; waitpid($pid,0) }
    }
}
sub diagnostics () {
    diag 'Service wait status: '.(defined($status) ? $status : 'still running');
    if (defined $status) { diag 'Signal: '.($status & 127).'; exit code: '.($status >> 8) }
    if (open my $fh,'<',"$dir/service.log") { local $/; diag(<$fh> // '') }
}
my $deadline = time + 15;
until (-S $path || !alive() || time >= $deadline) { sleep 0.02 }
unless (-S $path && alive()) { diagnostics(); BAIL_OUT('service did not start') }
my $loop = Linux::Event::Loop->new;
sub ping () {
    my ($reply,$error);
    my $client = PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,timeout=>2,
        on_ready=>sub ($c) { $c->ping(sub ($c,$r) { $reply=$r }) },
        on_error=>sub ($c,$e) { $error=$e });
    my $end = time + 3;
    while (!$reply && !$error && alive() && time < $end) { $loop->run_once(20) }
    $client->close;
    return $reply && $reply->{status} eq 'ok' && $reply->{value}{pong};
}
ok ping(), 'service answers before disconnect';
# A Unix socket peer can stop reading while still sending a request.
# This makes the reply encounter a broken pipe, without an EOF on the
# request side. No test-only RPC or timing race is needed.
my $peer = IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$path) or die $!;
shutdown($peer,SHUT_RD) or die "shutdown: $!";
my $body = encode_message({v=>1,type=>'request',id=>1,method=>'ping',args=>[]});
my $wire = pack('N',length($body)).$body;
is syswrite($peer,$wire),length($wire),'peer sends request after closing its read side';
# Give the server a bounded chance to process the failed reply.
my $end = time + 0.25;
while (alive() && time < $end) { sleep 0.01 }
ok alive(), 'broken reply does not kill the service';
close $peer;
if (alive()) {
    ok ping(), 'new client connects after broken reply';
    ok ping(), 'service remains usable after last client closes';
    kill 'TERM',$pid;
    $end = time + 3;
    while (alive() && time < $end) { sleep 0.02 }
    is $status,0,'service still responds to intentional shutdown';
} else {
    diagnostics();
    fail 'new client connects after broken reply';
    fail 'service remains usable after last client closes';
    fail 'service still responds to intentional shutdown';
}
done_testing;
