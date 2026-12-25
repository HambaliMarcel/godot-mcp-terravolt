@tool
extends RefCounted

## The WebSocket server the MCP server connects to. A client has to show the pairing token in the address:
## `ws://127.0.0.1:6505/?token=...`. The first message it gets is the notification `server.hello`.

signal changed

const Dispatcher := preload("dispatcher.gd")
const Errors := preload("errors.gd")
const Logging := preload("logging.gd")

const _HANDSHAKE_MS := 5_000
const _MAX_MESSAGE_BYTES := 16 * 1024 * 1024
const _CLOSE_BUSY := 1008
const _CLOSE_UNAUTHORIZED := 4401


class Client:
	extends RefCounted
	var id: int
	var address: String
	var socket: WebSocketPeer
	var since_ms := Time.get_ticks_msec()
	var ready := false


var max_clients := 8
var address := ""
var problem := ""

var _dispatcher: Dispatcher
var _logger: Logging
var _token := ""
var _tcp := TCPServer.new()
var _clients: Array[Client] = []
var _next_id := 1


func _init(dispatcher: Dispatcher, logger: Logging) -> void:
	_dispatcher = dispatcher
	_logger = logger


func is_listening() -> bool:
	return _tcp.is_listening()


func client_count() -> int:
	return _clients.filter(func(client: Client) -> bool: return client.ready).size()


func start(host: String, port: int, token: String) -> bool:
	stop()
	_token = token
	var error := _tcp.listen(port, host)
	if error == OK:
		problem = ""
		address = "%s:%d" % [host, port]
		_logger.info("listening", {"address": address})
	else:
		problem = "Port %d is taken" % port if error == ERR_ALREADY_IN_USE else error_string(error)
		_logger.error("listen_failed", {"host": host, "port": port, "problem": problem})
	_dispatcher.listen_address = address
	changed.emit()
	return error == OK


func stop() -> void:
	for client in _clients:
		client.socket.close(1001, "The server stopped")
		client.socket.poll()
	_clients.clear()
	_tcp.stop()
	address = ""
	changed.emit()


## Move data. Call it every frame.
func poll() -> void:
	while _tcp.is_connection_available():
		_accept(_tcp.take_connection())
	for client: Client in _clients.duplicate():
		client.socket.poll()
		match client.socket.get_ready_state():
			WebSocketPeer.STATE_CONNECTING:
				if Time.get_ticks_msec() - client.since_ms > _HANDSHAKE_MS:
					_clients.erase(client)
			WebSocketPeer.STATE_OPEN:
				if client.ready or _greet(client):
					_read(client)
			WebSocketPeer.STATE_CLOSED:
				_clients.erase(client)
				if client.ready:
					_logger.info("client_left", {"client": client.id, "code": client.socket.get_close_code()})
					changed.emit()


func _accept(connection: StreamPeerTCP) -> void:
	var client := Client.new()
	client.id = _next_id
	_next_id += 1
	client.address = "%s:%d" % [connection.get_connected_host(), connection.get_connected_port()]
	client.socket = WebSocketPeer.new()
	client.socket.inbound_buffer_size = _MAX_MESSAGE_BYTES
	client.socket.outbound_buffer_size = _MAX_MESSAGE_BYTES
	client.socket.heartbeat_interval = 15.0
	if client.socket.accept_stream(connection) == OK:
		_clients.append(client)


## Let a client in, or close the connection and say why.
func _greet(client: Client) -> bool:
	var given := client.socket.get_requested_url().get_slice("token=", 1).get_slice("&", 0).uri_decode()
	var authorized := given.sha256_text() == _token.sha256_text()
	if not authorized or client_count() >= max_clients:
		_logger.warn("client_refused", {"address": client.address, "token": authorized})
		client.socket.close(
			_CLOSE_BUSY if authorized else _CLOSE_UNAUTHORIZED,
			"Too many clients" if authorized else "The token is missing or wrong"
		)
		return false
	client.ready = true
	var hello := {"jsonrpc": "2.0", "method": "server.hello", "params": _dispatcher.server_info()}
	client.socket.send_text(JSON.stringify(hello))
	_logger.info("client_joined", {"client": client.id, "address": client.address})
	changed.emit()
	return true


func _read(client: Client) -> void:
	while client.socket.get_available_packet_count() > 0:
		var message := client.socket.get_packet()
		if client.socket.was_string_packet():
			_answer(client, message.get_string_from_utf8())


func _answer(client: Client, message: String) -> void:
	var answer: String = await _dispatcher.handle(client.id, message)
	if answer.is_empty() or client.socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	if client.socket.send_text(answer) != OK:
		var hint := "The answer is larger than %d MB. Ask for less." % (_MAX_MESSAGE_BYTES / 1024 / 1024)
		var failure := Errors.fail("transport.payload_too_large", hint)
		var id: Variant = JSON.parse_string(message)["id"]
		client.socket.send_text(JSON.stringify({"jsonrpc": "2.0", "id": id, "error": failure["error"]}))
