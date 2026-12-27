# `std/net/http`

RFC 9110 / RFC 9112 HTTP/1.1 client and server with keep-alive, chunked transfer, cookies, gzip, and SSE.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct Request` (L13): Parsed HTTP/1.1 request.
- `struct Response` (L24): HTTP/1.1 response.

## Functions
- `func valid_status(code: int) bool` — Pure helper: validates HTTP status code range (100..599).
- `func is_success_status(code: int) bool` — Pure helper: returns true for 2xx successful HTTP status codes.
- `func is_safe_method(method: str) bool` — Pure helper: returns true for standard HTTP methods.
- `func status_text(code: int) str` — Pure helper: returns RFC 9110 reason phrase for common HTTP status codes.
- `func crlf() str`
- `func header_get(headers: &map<str, str>, name: str) str` — Looks up an HTTP header case-insensitively (keys are normalized lowercase).
- `func header_set(headers: &mut map<str, str>, name: str, value: str)` — Sets a normalized lowercase HTTP header.
- `func text_response(status: int, body: str) Response` — Constructs a plain-text HTTP Response.
- `func json_response(status: int, json_body: str) Response` — Constructs a JSON HTTP Response.
- `func html_response(status: int, html_body: str) Response` — Constructs an HTML HTTP Response.
- `func gzip_response(resp: Response) Response` — Compresses a Response body with gzip and sets Content-Encoding: gzip.
- `func format_sse(event_name: str, data: str) str` — Formats a Server-Sent Events (SSE) message frame.
- `func parse_cookies(cookie_header: str) map<str, str>` — Parses an HTTP Cookie header ("a=1; b=2") into a map.
- `func find_header_end(buf: &list<byte>) int`
- `func parse_request(raw: &list<byte>) (Request, err)` — Parses a raw HTTP/1.1 request byte buffer into a Request struct.
- `func decode_chunked(raw: &list<byte>) (list<byte>, err)` — Decodes an HTTP/1.1 chunked transfer-encoded body.
- `func read_request(conn: &net::TcpConn, leftover: &mut list<byte>) (Request, bool, err)` — Reads one complete HTTP/1.1 request from a TcpConn (supporting Content-Length and keep-alive buffer).
- `func format_response(resp: &Response, keep_alive: bool) list<byte>` — Serializes an HTTP/1.1 Response into wire bytes with Content-Length and deterministic header order.
- `func write_response(conn: &net::TcpConn, resp: &Response, keep_alive: bool) err` — Writes a serialized HTTP/1.1 Response to conn.
- `func wants_keep_alive(req: &Request) bool` — Returns true when an HTTP/1.1 request allows persistent keep-alive connections.
- `func format_request( method:     str, host_hdr:   str, path_query: str, headers:    &map<str, str>, body:       &list<byte> ) list<byte>` — Formats an outbound HTTP/1.1 client request.
- `func parse_response(raw: &list<byte>) (Response, err)` — Parses an HTTP/1.1 response from raw wire bytes (handling Content-Length and chunked transfer).
- `func close_tcp_err(conn: &mut net::TcpConn, problem: err) err`
- `func do_request( method:  str, raw_url: str, headers: map<str, str>, body:    list<byte> ) (Response, err)` — Performs an HTTP/1.1 request to raw_url (http://host:port/path?query) and returns the Response.
- `func get(raw_url: str) (Response, err)` — Performs an HTTP/1.1 GET request.
- `func post(raw_url: str, content_type: str, body: list<byte>) (Response, err)` — Performs an HTTP/1.1 POST request with Content-Type and body.

## Verified Laws
- `law status_code_bounds` (L411)
- `law success_status_range` (L419)
- `law success_implies_valid_status` (L427)
- `law safe_methods_readonly` (L456)
- `law status_text_standard` (L464)
- `law status_invalid_lt_100` (L472)
