"""WebSocket server the game connects to. Sends skeleton frames and punch events as JSON.

The event fields follow the MultiPlay SDK design (player_id, action_name, confidence,
intensity, timestamp_ms). "technique", "hand" and "lead" are extra fields for this game.

The first message a game receives after connecting is an "info" message that lists the
punch names this tracker can send, so the game only asks for punches it can be given:
    {"type": "info", "techniques": ["jab", "cross", "hook", "uppercut"]}
"""

import json
import socket
import threading
import time

from websockets.exceptions import ConnectionClosed
from websockets.sync.server import serve


# Every punch name an event can carry in "technique", apart from "punch" (a punch whose
# type was unclear). The written rules can produce the first four. A trained model can
# produce the last three only if it was trained on examples of them.
ALL_TECHNIQUES = ["jab", "cross", "hook", "uppercut", "shovel", "overhand", "hammer"]
RULE_TECHNIQUES = ALL_TECHNIQUES[:4]


def info_message(techniques):
    """The message that tells the game which punches it can expect. Always in the order of
    ALL_TECHNIQUES, whatever order they were given in."""
    return {"type": "info", "techniques": [name for name in ALL_TECHNIQUES if name in techniques]}


def port_is_free(port, host="127.0.0.1"):
    """True if nothing is listening on the port yet. The tracker asks this before it loads
    its models or touches the camera, so that a second tracker stops at once and two of
    them never share the camera.

    It tries to open the port the same way the server below does, then lets go of it."""
    try:
        socket.create_server((host, port)).close()
    except OSError:
        return False
    return True


def port_taken_message(port):
    return (f"Another tracker is already running on port {port}, so this one is stopping.\n"
            "Close the other tracker (or fake_sender) and try again, or give this one a different --port.")


class EventServer:
    def __init__(self, port=8765, host="127.0.0.1", techniques=RULE_TECHNIQUES):
        """techniques: the punch names this tracker can produce, sent to each game as it connects."""
        self._info = json.dumps(info_message(techniques), separators=(",", ":"))
        self._clients = set()
        self._lock = threading.Lock()
        try:
            # close_timeout: when the tracker stops it says goodbye to the game and waits
            # for the reply. A game that has frozen never replies, so wait one second, not
            # the usual ten, or the tracker would hang about after it was told to stop.
            self._server = serve(self._handler, host, port, close_timeout=1)
        except OSError as error:
            # The tracker checks the port first (port_is_free), so this is only reached if
            # something took the port in the moments since.
            raise SystemExit(f"Could not open port {port} ({error}).\n" + port_taken_message(port))
        threading.Thread(target=self._server.serve_forever, daemon=True).start()

    def _handler(self, websocket):
        # Sent before the game joins the list of clients, so it is the first thing it gets.
        try:
            websocket.send(self._info)
        except ConnectionClosed:
            return
        with self._lock:
            self._clients.add(websocket)
        print("Game connected")
        try:
            for _ in websocket:
                pass
        except ConnectionClosed:
            pass
        finally:
            with self._lock:
                self._clients.discard(websocket)
            print("Game disconnected")

    @property
    def connected(self):
        return len(self._clients) > 0

    def send(self, message):
        text = json.dumps(message, separators=(",", ":"))
        with self._lock:
            clients = list(self._clients)
        for client in clients:
            try:
                client.send(text)
            except Exception:
                with self._lock:
                    self._clients.discard(client)

    def hit(self, hit_id, hand, lead, intensity, player_id=0):
        """An early hit: a punch is landing but has not been named yet. The game reacts to
        this at once (sound, pad knocked back). The "event" with the same id follows."""
        self.send({
            "type": "hit",
            "player_id": player_id,
            "id": int(hit_id),
            "hand": hand,
            "lead": bool(lead),
            "intensity": round(float(intensity), 3),
            "timestamp_ms": int(time.time() * 1000),
        })

    def strike(self, hand, technique, lead, intensity, confidence=1.0, player_id=0, hit_id=0, early=False):
        self.send({
            "type": "event",
            "player_id": player_id,
            "id": int(hit_id),  # matches the earlier "hit" message, if there was one
            "early": bool(early),  # True if a "hit" was already sent for this punch
            "action_name": "punching_jabbing",
            "technique": technique,  # one of ALL_TECHNIQUES, or punch if unclear
            "hand": hand,  # left or right, the player's own
            "lead": bool(lead),  # True if thrown with the front hand
            "confidence": round(float(confidence), 2),
            "intensity": round(float(intensity), 3),
            "timestamp_ms": int(time.time() * 1000),
        })

    def pose(self, points, aspect=16 / 9, player_id=0):
        """points: 33 items of [x, y, visibility], x and y from 0 to 1 in the mirrored picture."""
        self.send({"type": "pose", "player_id": player_id, "aspect": round(float(aspect), 4), "points": points})

    def close(self):
        """Stops listening and says goodbye to a connected game (see close_timeout above)."""
        self._server.shutdown()
