extends RefCounted

const PATH := "user://controls.cfg"
const ABILITIES := ["ability_q", "ability_w", "ability_e", "ability_r"]
const ACTIONS := [
	["pan_up", "Camera", "Pan up", [KEY_UP]],
	["pan_down", "Camera", "Pan down", [KEY_DOWN]],
	["pan_left", "Camera", "Pan left", [KEY_LEFT]],
	["pan_right", "Camera", "Pan right", [KEY_RIGHT]],
	["cam_follow", "Camera", "Toggle follow", [KEY_C]],
	["cam_center", "Camera", "Centre on hero / selection", [KEY_SPACE]],
	["ability_q", "Hero", "First ability", [KEY_Q]],
	["ability_w", "Hero", "Second ability", [KEY_W]],
	["ability_e", "Hero", "Third ability", [KEY_E]],
	["ability_r", "Hero", "Ultimate", [KEY_R]],
	["item_1", "Hero", "Use item 1", [KEY_1]],
	["item_2", "Hero", "Use item 2", [KEY_2]],
	["item_3", "Hero", "Use item 3", [KEY_3]],
	["item_4", "Hero", "Use item 4", [KEY_4]],
	["item_5", "Hero", "Use item 5", [KEY_5]],
	["item_6", "Hero", "Use item 6", [KEY_6]],
	["recall", "Hero", "Return to base", [KEY_B]],
	["shop", "Hero", "Shop", [KEY_P]],
	["scoreboard", "General", "Scoreboard (hold)", [KEY_TAB]],
	["order_stop", "Hero", "Stop", [KEY_H]],
	["order_attack_move", "Hero", "Attack-move", [KEY_F]],
	["card_1", "Commander card", "Card slot 1 (top row)", [KEY_Q]],
	["card_2", "Commander card", "Card slot 2", [KEY_W]],
	["card_3", "Commander card", "Card slot 3", [KEY_E]],
	["card_4", "Commander card", "Card slot 4", [KEY_R]],
	["card_5", "Commander card", "Card slot 5 (middle row)", [KEY_A]],
	["card_6", "Commander card", "Card slot 6", [KEY_S]],
	["card_7", "Commander card", "Card slot 7", [KEY_D]],
	["card_8", "Commander card", "Card slot 8", [KEY_F]],
	["card_9", "Commander card", "Card slot 9 (bottom row)", [KEY_Z]],
	["card_10", "Commander card", "Card slot 10", [KEY_X]],
	["card_11", "Commander card", "Card slot 11", [KEY_C]],
	["card_12", "Commander card", "Card slot 12", [KEY_V]],
	["select_idle_worker", "Commander", "Select idle worker", [KEY_F1]],
	["select_army", "Commander", "Select all soldiers", [KEY_F2]],
	["select_keep", "Commander", "Select keep", [KEY_F3]],
	["group_1", "Control groups", "Group 1", [KEY_1]],
	["group_2", "Control groups", "Group 2", [KEY_2]],
	["group_3", "Control groups", "Group 3", [KEY_3]],
	["group_4", "Control groups", "Group 4", [KEY_4]],
	["group_5", "Control groups", "Group 5", [KEY_5]],
	["group_6", "Control groups", "Group 6", [KEY_6]],
	["group_7", "Control groups", "Group 7", [KEY_7]],
	["group_8", "Control groups", "Group 8", [KEY_8]],
	["group_9", "Control groups", "Group 9", [KEY_9]],
	["group_0", "Control groups", "Group 0", [KEY_0]],
	["game_menu", "General", "Game menu", [KEY_ESCAPE]],
]


static func load_and_apply() -> void:
	var cfg := ConfigFile.new()
	cfg.load(PATH)
	for a in ACTIONS:
		_set_events(a[0], cfg.get_value("keys", a[0], a[3]))


static func keys(action: String) -> Array:
	var out := []
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			out.append((ev as InputEventKey).physical_keycode)
	return out


static func set_key(action: String, index: int, keycode: int) -> void:
	var current := keys(action)
	while current.size() <= index:
		current.append(KEY_NONE)
	current[index] = keycode
	_set_events(action, current.filter(func(k: int) -> bool: return k != KEY_NONE))
	_save()


static func reset_all() -> void:
	for a in ACTIONS:
		_set_events(a[0], a[3])
	_save()


static func key_name(keycode: int) -> String:
	return OS.get_keycode_string(keycode) if keycode != KEY_NONE else "-"


static func label(action: String) -> String:
	var k := keys(action)
	return key_name(k[0]) if not k.is_empty() else ""


static func _set_events(action: String, codes: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	InputMap.action_erase_events(action)
	for k in codes:
		var ev := InputEventKey.new()
		ev.physical_keycode = int(k)
		InputMap.action_add_event(action, ev)


static func _save() -> void:
	var cfg := ConfigFile.new()
	for a in ACTIONS:
		cfg.set_value("keys", a[0], keys(a[0]))
	cfg.save(PATH)
