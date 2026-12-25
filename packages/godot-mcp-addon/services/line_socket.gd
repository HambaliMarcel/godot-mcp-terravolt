@tool
extends RefCounted

## A TCP connection that carries one message per line.

const _MAX_LINE_BYTES := 32 * 1024 * 1024
const _NEWLINE := 10

var _peer: StreamPeerTCP
var _in := PackedByteArray()
var _out := PackedByteArray()


func _init(peer: StreamPeerTCP) -> void:
	_peer = peer


func is_open() -> bool:
	return _peer.get_status() in [StreamPeerTCP.STATUS_CONNECTING, StreamPeerTCP.STATUS_CONNECTED]


func close() -> void:
	_peer.disconnect_from_host()


func send(message: String) -> void:
	_out.append_array((message + "\n").to_utf8_buffer())
	_flush()


## Move data in both directions, and return the messages that arrived. Call it every frame.
func poll() -> PackedStringArray:
	_peer.poll()
	_flush()
	var messages := PackedStringArray()
	if _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return messages
	var count := _peer.get_available_bytes()
	if count > 0:
		_in.append_array(_peer.get_data(count)[1])
	var start := 0
	var end := _in.find(_NEWLINE)
	while end >= 0:
		messages.append(_in.slice(start, end).get_string_from_utf8())
		start = end + 1
		end = _in.find(_NEWLINE, start)
	_in = _in.slice(start)
	if _in.size() > _MAX_LINE_BYTES:
		close()
	return messages


func _flush() -> void:
	if _out.is_empty() or _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	var sent: Array = _peer.put_partial_data(_out)
	if sent[0] == OK:
		_out = _out.slice(sent[1])
