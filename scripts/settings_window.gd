extends PanelContainer

const Ui = preload("res://scripts/ui_theme.gd")

# A window over the menu or the match, with a title on top and ways to reset and leave at the bottom.


# Returns the column to fill, between the title and the buttons.
func _open(title: String, least: Vector2, gap: int, reset: Callable) -> VBoxContainer:
	add_theme_stylebox_override("panel", Ui.frame("panel", 20))
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	custom_minimum_size = least
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	var frame := Ui.column(self, gap)
	Ui.heading(frame, title, 28, 700)
	var body := Ui.column(frame, gap)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var buttons := Ui.row(frame)
	Ui.button(buttons, "Reset to defaults", reset)
	Ui.gap(buttons)
	Ui.button(buttons, "Done", queue_free).custom_minimum_size.x = 120
	return body
