/*
Minimal HTTP/1.1 client over core:net and core:crypto/tls. See spec section 4.3.

core:crypto/tls offers TLS 1.3 only and needs a blocking socket. Both suit api2.cursor.sh
and the single-threaded agent loop (spec section 4.10).
*/
package http
