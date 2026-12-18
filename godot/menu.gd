extends Node2D
## The menu: the first screen of the game. Four cards in a row, one for each mode. The
## left and right arrow keys choose a card and Enter or Space starts that round.
##
## How it fits with the other files:
##   main.gd    shows this node only while its state is MENU, and sends key presses here
##              (key_pressed). Starting a round goes back through main.gd (start_from_menu).
##   store.gd   keeps the best score of each mode, written on the cards.
##   pages.gd   the C key opens the training check-in from here, as it does in the game.
##
## The parts that only work something out (which card is next, where the cards go, what a
## line says) are static functions, so tests/test_menu.gd can check them without a scene.

const Store := preload("res://store.gd")

## The cards from left to right. "mode" is one of main.gd's MODE_KEYS.
const CARDS := [
	{"mode": "hands", "name": "Hands", "about": "Left or right"},
	{"mode": "techniques", "name": "Techniques", "about": "One punch at a time"},
	{"mode": "pads", "name": "Pads", "about": "Combinations and slips"},
	{"mode": "free", "name": "Free bag", "about": "No timer"},
]
const FIRST_CARD := 2  # Pads is chosen when the game opens

const WHITE := Color(1, 1, 1)
const MUTED := Color(0.56, 0.56, 0.56)
const BACKGROUND := Color(0.078, 0.078, 0.078)
const CARD_COLOUR := Color(0.11, 0.11, 0.11)
const OUTLINE := Color(0.2, 0.2, 0.2)
const CHOSEN_OUTLINE := Color(1.0, 0.76, 0.28)  # main.gd's LEFT_COLOUR
# The pictures on the cards use the colours of the things they show in the game.
const LEFT_HAND := Color(1.0, 0.76, 0.28)
const RIGHT_HAND := Color(0.33, 0.66, 1.0)
const BAG_RED := Color(0.78, 0.2, 0.18)
const BAG_BAND := Color(0.24, 0.07, 0.07)
const METAL := Color(0.56, 0.56, 0.56)
const LEATHER := Color(0.22, 0.22, 0.22)
# How far a picture on a card that is not chosen is faded towards the card behind it.
const FADE := 0.6

# The same three text sizes as hud.gd.
const SMALL := 15
const MEDIUM := 22
const LARGE := 48

const SCREEN := Vector2(1280, 720)
const CARD_SIZE := Vector2(200, 280)
const CHOSEN_SIZE := Vector2(280, 380)
const CARD_GAP := 30.0
const CARDS_MIDDLE_Y := 370.0  # every card is centred on this height
const LEVEL_Y := 612.0  # baseline of the Easy Medium Hard row
const WORD_GAP := 28.0  # between two words of the level row, as in hud.gd's top line

var selected := FIRST_CARD
var bests: Array[int] = [0, 0, 0, 0]  # best score for each card, 0 for none

@onready var game: Node2D = get_parent()
@onready var drill: Node = get_node("../PadDrill")
@onready var pages: Node = get_node("../Pages")
@onready var font: Font = game.font
# The tracker's receiver is found by its path and not by its name, PoseReceiver. The name
# only exists while the whole game is running, and tests/test_menu.gd loads this script
# without the game.
@onready var receiver: Node = get_node("/root/PoseReceiver")


## Which card comes after moving one step left (-1) or right (+1). Stops at the ends.
static func moved(card: int, step: int) -> int:
	return clampi(card + step, 0, CARDS.size() - 1)


## The card for one of main.gd's MODE_KEYS, or the first card for a name it does not know.
static func card_of(key: String) -> int:
	for i in CARDS.size():
		var card: Dictionary = CARDS[i]
		if card["mode"] == key:
			return i
	return FIRST_CARD


static func mode_key(card: int) -> String:
	var info: Dictionary = CARDS[card]
	var key: String = info["mode"]
	return key


## A pad level kept between 0 and the last level. count is how many levels there are.
static func clamped_level(level: int, count: int) -> int:
	return clampi(level, 0, count - 1)


## Only Pads has levels, so only its card shows the Easy Medium Hard row.
static func has_levels(card: int) -> bool:
	return mode_key(card) == "pads"


## Free bag has no score to beat. The other three keep a best score.
static func keeps_best(card: int) -> bool:
	return mode_key(card) != "free"


## The line near the bottom of a card. Empty until a round has been finished.
static func best_text(best: int) -> String:
	return "Best %d" % best if best > 0 else ""


## The keys written at the bottom, as two rows. Each entry is [keys, what they do].
## The first row is what you need to start a round and is written larger. The level keys
## are named only on the Pads card. Space and 1 2 3 also work but are left out so the
## rows stay short.
static func hint_rows(card: int) -> Array:
	var main_row := [["Left  Right", "choose a round"]]
	if has_levels(card):
		main_row.append(["Up  Down", "change level"])
	main_row.append(["Enter", "start"])
	return [main_row, [["C", "check-in"], ["P", "position check"], ["F", "full screen"], ["Esc", "quit"]]]


## Where the four cards go when the given one is chosen. The chosen card is larger and
## the row as a whole stays in the middle of the screen.
static func card_rects(chosen: int) -> Array[Rect2]:
	var total := CARD_SIZE.x * (CARDS.size() - 1) + CHOSEN_SIZE.x + CARD_GAP * (CARDS.size() - 1)
	var x := (SCREEN.x - total) / 2.0
	var rects: Array[Rect2] = []
	for i in CARDS.size():
		var size := CHOSEN_SIZE if i == chosen else CARD_SIZE
		rects.append(Rect2(Vector2(x, CARDS_MIDDLE_Y - size.y / 2.0), size))
		x += size.x + CARD_GAP
	return rects


## Called by main.gd each time the menu comes on screen. The best scores are read from
## disk here and not in _draw, which runs every frame.
func refresh() -> void:
	for i in CARDS.size():
		bests[i] = Store.best(mode_key(i), drill.level) if keeps_best(i) else 0


## Puts the choice on the card of the mode that was just played.
func choose_mode(key: String) -> void:
	selected = card_of(key)


## main.gd sends every key here while the menu is showing, except F and Esc.
func key_pressed(key: int) -> void:
	match key:
		KEY_LEFT:
			selected = moved(selected, -1)
		KEY_RIGHT:
			selected = moved(selected, 1)
		KEY_UP:
			_set_level(drill.level + 1)
		KEY_DOWN:
			_set_level(drill.level - 1)
		KEY_1, KEY_2, KEY_3:
			_set_level(key - KEY_1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			game.start_from_menu(mode_key(selected))
		KEY_C:
			pages.open_checkin()
		KEY_P:
			game.open_setup()


func _set_level(level: int) -> void:
	if not has_levels(selected):
		return
	drill.level = clamped_level(level, drill.LEVELS.size())
	# Each pad level has its own best score.
	refresh()


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


func _draw() -> void:
	# Cover the line main.gd draws between the two halves.
	draw_rect(Rect2(Vector2.ZERO, SCREEN), BACKGROUND)
	_centred("Choose your round", SCREEN.x / 2.0, 104.0, LARGE, WHITE)
	var status := "Tracker connected" if receiver.connected else "No tracker yet, the keys still work"
	_centred(status, SCREEN.x / 2.0, 140.0, SMALL, MUTED)
	var rects := card_rects(selected)
	for i in CARDS.size():
		_card(i, rects[i])
	if has_levels(selected):
		_level_row()
	var rows := hint_rows(selected)
	_hint_row(rows[0], 664.0, MEDIUM)
	_hint_row(rows[1], 700.0, SMALL)


func _centred(text: String, middle_x: float, y: float, size: int, colour: Color) -> void:
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, Vector2(middle_x - width / 2.0, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, colour)


func _card(number: int, rect: Rect2) -> void:
	var info: Dictionary = CARDS[number]
	var title: String = info["name"]
	var about: String = info["about"]
	var chosen := number == selected
	var middle := rect.position.x + rect.size.x / 2.0
	draw_rect(rect, CARD_COLOUR)
	draw_rect(rect, CHOSEN_OUTLINE if chosen else OUTLINE, false, 3.0 if chosen else 1.0)
	_centred(title, middle, rect.position.y + 56.0, MEDIUM, WHITE if chosen else MUTED)
	_centred(about, middle, rect.position.y + 86.0, SMALL, WHITE if chosen else MUTED)
	_centred(best_text(bests[number]), middle, rect.end.y - 32.0, MEDIUM, WHITE if chosen else MUTED)
	# The picture sits between the two lines at the top and the best score at the bottom,
	# and grows with the card.
	var size := rect.size.x / CARD_SIZE.x
	draw_set_transform(Vector2(middle, rect.position.y + rect.size.y * 0.59), 0.0, Vector2(size, size))
	_picture(mode_key(number), 0.0 if chosen else FADE)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## One row of keys, centred: the key in white and what it does in grey after it.
func _hint_row(pairs: Array, y: float, size: int) -> void:
	var inner := 10.0 if size == MEDIUM else 7.0  # between a key and what it does
	var outer := 44.0 if size == MEDIUM else 28.0  # between one pair and the next
	var total := -outer
	for pair: Array in pairs:
		var keys: String = pair[0]
		var does: String = pair[1]
		total += outer + _text_width(keys, size) + inner + _text_width(does, size)
	var x := (SCREEN.x - total) / 2.0
	for pair: Array in pairs:
		var keys: String = pair[0]
		var does: String = pair[1]
		draw_string(font, Vector2(x, y), keys, HORIZONTAL_ALIGNMENT_LEFT, -1, size, WHITE)
		x += _text_width(keys, size) + inner
		draw_string(font, Vector2(x, y), does, HORIZONTAL_ALIGNMENT_LEFT, -1, size, MUTED)
		x += _text_width(does, size) + outer


func _text_width(text: String, size: int) -> float:
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


## A colour faded towards the card, for the pictures on cards that are not chosen.
func _faded(colour: Color, fade: float) -> Color:
	return colour.lerp(CARD_COLOUR, fade)


## The picture for one mode, drawn around (0, 0) in a space about 120 wide and 110 high.
## Each one is made of things already in the game: your two hands in their colours, the
## bag, the coach's mitts.
func _picture(mode: String, fade: float) -> void:
	match mode:
		"hands":
			# Your two hands, as the skeleton shows them.
			draw_circle(Vector2(-32, 0), 24.0, _faded(LEFT_HAND, fade))
			draw_circle(Vector2(32, 0), 24.0, _faded(RIGHT_HAND, fade))
		"techniques":
			# One hand on its way to the bag.
			_bag_picture(Vector2(26, -55), fade)
			draw_line(Vector2(-58, 8), Vector2(-36, 8), _faded(LEFT_HAND, fade), 4.0)
			draw_circle(Vector2(-20, 8), 16.0, _faded(LEFT_HAND, fade))
		"pads":
			# The coach's two mitts.
			for x: float in [-34.0, 34.0]:
				draw_circle(Vector2(x, 0), 30.0, _faded(LEATHER, fade * 0.5))
				draw_circle(Vector2(x, 0), 20.0, _faded(BAG_RED, fade))
				draw_circle(Vector2(x, 0), 5.0, _faded(WHITE, fade))
		"free":
			_bag_picture(Vector2(0, -55), fade)


## A small bag hanging from its mount, like bag.gd draws the real one. top is the mount.
func _bag_picture(top: Vector2, fade: float) -> void:
	var metal := _faded(METAL, fade)
	draw_line(top + Vector2(-12, 0), top + Vector2(12, 0), metal, 3.0)
	draw_line(top, top + Vector2(0, 14), metal, 2.0)
	for x: float in [-16.0, 0.0, 16.0]:
		draw_line(top + Vector2(0, 14), top + Vector2(x, 28), metal, 2.0)
	var body := Rect2(top + Vector2(-21, 26), Vector2(42, 84))
	draw_rect(body, _faded(BAG_RED, fade))
	for y: float in [10.0, 66.0]:
		draw_rect(Rect2(body.position + Vector2(0, y), Vector2(42, 7)), _faded(BAG_BAND, fade * 0.5))


## "Easy  Medium  Hard" under the cards, the current one white and underlined like the
## current mode in hud.gd's top line.
func _level_row() -> void:
	var names: Array[String] = []
	var total := 0.0
	for level: Dictionary in drill.LEVELS:
		var level_name: String = level["name"]
		names.append(level_name.capitalize())
		total += font.get_string_size(names[-1], HORIZONTAL_ALIGNMENT_LEFT, -1, MEDIUM).x
	total += WORD_GAP * (names.size() - 1)
	var x := (SCREEN.x - total) / 2.0
	for i in names.size():
		var current: bool = i == drill.level
		var width := font.get_string_size(names[i], HORIZONTAL_ALIGNMENT_LEFT, -1, MEDIUM).x
		draw_string(font, Vector2(x, LEVEL_Y), names[i], HORIZONTAL_ALIGNMENT_LEFT, -1, MEDIUM, WHITE if current else MUTED)
		if current:
			draw_line(Vector2(x, LEVEL_Y + 10.0), Vector2(x + width, LEVEL_Y + 10.0), WHITE, 2.0)
		x += width + WORD_GAP
