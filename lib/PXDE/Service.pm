package PXDE::Service;
use v5.36;
our $VERSION = '0.001';
1;
__END__

=head1 NAME

PXDE::Service - Shared desktop services for PXDE

=head1 DESCRIPTION

PXDE::Service is a local service for the PXDE desktop. It lets desktop
programs share work instead of doing the same work every time they start.

This first version is a development checkpoint. It provides a secure
local socket, an asynchronous client and event subscriptions. It does not yet load desktop
entries, icons or X11 state.

See L<PXDE::Service::Client>, L<PXDE::Service::Server> and
L<PXDE::Service::Protocol>.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
