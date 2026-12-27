# `std/net`

TCP, UDP, and Unix-domain sockets with non-blocking poll multiplexing.

Verified laws (Lean 4.34.0 replayed): **13**

## Types
- `struct TcpListener` (L9): A listening TCP socket bound to a local IPv4 address and port.
- `struct TcpConn` (L17): A connected TCP stream socket.
- `struct UdpSocket` (L25): A bound UDP datagram socket.
- `struct UnixConn` (L33): A connected Unix-domain stream socket (AF_UNIX).
- `struct Poller` (L40): A Linux epoll event-loop multiplexer descriptor.
- `struct PollEvent` (L46): One readiness event returned by poller_wait.

## Functions
- `func poll_in() int` — Poll event flags matching POSIX POLLIN / POLLOUT / POLLERR / POLLHUP.
- `func poll_out() int`
- `func poll_err() int`
- `func poll_hup() int`
- `func epoll_in() int` — Epoll event flags matching Linux EPOLLIN / EPOLLOUT / EPOLLERR / EPOLLHUP / EPOLLRDHUP.
- `func epoll_out() int`
- `func epoll_err() int`
- `func epoll_hup() int`
- `func epoll_rdhup() int`
- `func epoll_ctl_add() int` — Epoll control operations matching EPOLL_CTL_ADD / EPOLL_CTL_DEL / EPOLL_CTL_MOD.
- `func epoll_ctl_del() int`
- `func epoll_ctl_mod() int`
- `func valid_epoll_op(op: int) bool` — Pure helper: validates epoll_ctl operation code (1=ADD, 2=DEL, 3=MOD).
- `func clamp_epoll_batch(n: int) int` — Pure helper: clamps epoll_wait batch size into [1, 1024] (default 64 when < 1).
- `func normalize_epoll_timeout(ms: int) int` — Pure helper: normalizes negative epoll timeout values to -1 (wait indefinitely).
- `func mask_has_in(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLIN (bit 0) set.
- `func mask_has_out(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLOUT (bit 2) set.
- `func mask_has_err_or_hup(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLERR or EPOLLHUP set.
- `func mask_has_rdhup(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLRDHUP (bit 13) set.
- `func shut_rd() int` — Shutdown direction flags (SHUT_RD, SHUT_WR, SHUT_RDWR).
- `func shut_wr() int`
- `func shut_rdwr() int`
- `func valid_bind_port(port: int) bool` — Pure helper: validates TCP/UDP port for bind (0 allows ephemeral OS assignment).
- `func valid_dial_port(port: int) bool` — Pure helper: validates TCP/UDP port for outbound dial/send (1..65535).
- `func valid_ipv4_octet(v: int) bool` — Pure helper: validates an IPv4 octet value (0..255).
- `func valid_shutdown_how(how: int) bool` — Pure helper: validates shutdown mode (0, 1, or 2).
- `func clamp_backlog(n: int) int` — Pure helper: clamps backlog into [1, 4096].
- `func is_valid_ipv4(text: str) bool` — Validates dotted-quad IPv4 string ("a.b.c.d").
- `func parse_host_port(addr: str) (str, int, err)` — Splits "host:port" into (host, port).
- `func listen_tcp(host: str, port: int) (TcpListener, err)` — Opens a TCP listening socket on host:port (port 0 chooses an available ephemeral port).
- `func accept(listener: &TcpListener) (TcpConn, err)` — Accepts one incoming TCP connection on listener.
- `func close_listener(listener: &mut TcpListener) err` — Closes a TcpListener.
- `func dial_tcp(host: str, port: int) (TcpConn, err)` — Connects to a remote TCP server at host:port.
- `func tcp_read(conn: &TcpConn, max_len: int) (list<byte>, err)` — Reads up to max_len bytes from a TCP connection (empty list indicates peer EOF).
- `func tcp_read_exact(conn: &TcpConn, n: int) (list<byte>, err)` — Reads exactly n bytes from a TCP connection, returning an error if EOF occurs early.
- `func tcp_write(conn: &TcpConn, data: list<byte>) (int, err)` — Writes data to a TCP connection, returning bytes written.
- `func tcp_write_all(conn: &TcpConn, data: &list<byte>) err` — Writes every byte in data to a TCP connection.
- `func tcp_shutdown(conn: &TcpConn, how: int) err` — Shuts down read, write, or both halves of a TCP connection.
- `func tcp_close(conn: &mut TcpConn) err` — Closes a TCP connection.
- `func bind_udp(host: str, port: int) (UdpSocket, err)` — Binds a UDP socket on host:port (port 0 assigns an ephemeral port).
- `func udp_send_to(sock: &UdpSocket, ip: str, port: int, data: list<byte>) (int, err)` — Sends a UDP datagram to ip:port.
- `func udp_recv_from(sock: &UdpSocket, max_len: int) (list<byte>, str, int, err)` — Receives one UDP datagram, returning (payload, peer_ip, peer_port, err).
- `func udp_close(sock: &mut UdpSocket) err` — Closes a UDP socket.
- `func dial_unix(socket_path: str) (UnixConn, err)` — Connects to a Unix-domain stream socket (prefix '@' for Linux abstract namespace).
- `func unix_read(conn: &UnixConn, max_len: int) (list<byte>, err)` — Reads up to max_len bytes from a Unix-domain stream socket.
- `func unix_read_exact(conn: &UnixConn, n: int) (list<byte>, err)` — Reads exactly n bytes from a Unix-domain stream socket.
- `func unix_write_all(conn: &UnixConn, data: &list<byte>) err` — Writes all bytes in data to a Unix-domain stream socket.
- `func unix_close(conn: &mut UnixConn) err` — Closes a Unix-domain socket.
- `func poll_fd(fd: int, events: int, timeout_ms: int) (int, err)` — Polls a single raw socket descriptor with timeout_ms (< 0 waits indefinitely).
- `func poll_many(fds: list<int>, events: list<int>, timeout_ms: int) (list<int>, err)` — Polls multiple raw socket descriptors with timeout_ms, returning revents for each.
- `func set_nonblocking(fd: int, nonblocking: bool) err` — Enables or disables O_NONBLOCK on a raw socket descriptor.
- `func set_listener_nonblocking(listener: &TcpListener, nonblocking: bool) err` — Enables or disables O_NONBLOCK on a TcpListener.
- `func set_conn_nonblocking(conn: &TcpConn, nonblocking: bool) err` — Enables or disables O_NONBLOCK on a TcpConn.
- `func accept_nb(listener: &TcpListener) (TcpConn, bool, err)` — Non-blocking accept returning (conn, has_conn, err); has_conn == false with noerr means EAGAIN.
- `func tcp_read_nb(conn: &TcpConn, max_len: int) (list<byte>, bool, bool, err)` — Non-blocking read returning (bytes, would_block, eof, err).
- `func tcp_write_nb(conn: &TcpConn, data: list<byte>) (int, bool, err)` — Non-blocking write returning (bytes_sent, would_block, err).
- `func poller_new() (Poller, err)` — Creates a new Linux epoll event-loop Poller.
- `func poller_add(p: &Poller, fd: int, events: int, token: int) err` — Registers fd with events and opaque user token on poller p.
- `func poller_mod(p: &Poller, fd: int, events: int, token: int) err` — Updates the interest mask and user token for fd on poller p.
- `func poller_del(p: &Poller, fd: int) err` — Removes fd from poller p.
- `func poller_wait(p: &Poller, max_events: int, timeout_ms: int) (list<PollEvent>, err)` — Waits for up to max_events ready events (timeout_ms < 0 waits indefinitely).
- `func poller_close(p: &mut Poller) err` — Closes a Poller (idempotent).

## Verified Laws
- `law bind_port_allows_ephemeral_zero` (L445)
- `law dial_port_rejects_zero` (L453)
- `law dial_port_implies_bind_port` (L461)
- `law ipv4_octet_bounds` (L485)
- `law shutdown_constants_valid` (L493)
- `law clamp_backlog_bounds` (L501)
- `law epoll_op_valid_range` (L518)
- `law clamp_epoll_batch_bounds` (L523)
- `law normalize_epoll_timeout_bounds` (L527)
- `law epoll_mask_in_flag` (L531)
- `law epoll_mask_out_flag` (L536)
- `law epoll_mask_err_hup_flags` (L541)
- `law epoll_mask_rdhup_flag` (L547)
