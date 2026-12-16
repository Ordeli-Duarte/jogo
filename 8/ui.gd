class_name GameUI
extends CanvasLayer
## On-screen UI: messages, money, talk button, dialogue box and shop panel.
## Works with mouse and touch (Godot sends touch to buttons as mouse input).

var message_label: Label
var money_label: Label
var prompt_button: Button
var dialog_panel: PanelContainer
var dialog_label: Label
var dialog_button: Button
var shop_panel: PanelContainer
var shop_title: Label
var shop_list: VBoxContainer

var menu_button: Button
var menu: GameMenu
var battle: BattleScreen

signal menu_requested

var _dialog_lines: Array = []
var _dialog_done: Callable
var _prompt_callback: Callable


func _ready() -> void:
	_build()


func _build() -> void:
	# messages, top left
	message_label = Label.new()
	message_label.position = Vector2(20, 20)
	message_label.add_theme_font_size_override("font_size", 28)
	add_child(message_label)

	# money, under the messages
	money_label = Label.new()
	money_label.position = Vector2(20, 64)
	money_label.add_theme_font_size_override("font_size", 22)
	add_child(money_label)

	# talk button, bottom center, shown only near someone
	prompt_button = Button.new()
	prompt_button.text = "Falar"
	prompt_button.custom_minimum_size = Vector2(220, 70)
	prompt_button.visible = false
	prompt_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	prompt_button.offset_left = -110
	prompt_button.offset_right = 110
	prompt_button.offset_top = -140
	prompt_button.offset_bottom = -70
	prompt_button.pressed.connect(_on_prompt_pressed)
	add_child(prompt_button)

	# dialogue box, bottom wide
	dialog_panel = PanelContainer.new()
	dialog_panel.visible = false
	dialog_panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	dialog_panel.offset_left = 40
	dialog_panel.offset_right = -40
	dialog_panel.offset_top = -210
	dialog_panel.offset_bottom = -20
	add_child(dialog_panel)
	var dialog_box := VBoxContainer.new()
	dialog_panel.add_child(dialog_box)
	dialog_label = Label.new()
	dialog_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dialog_label.add_theme_font_size_override("font_size", 24)
	dialog_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dialog_box.add_child(dialog_label)
	dialog_button = Button.new()
	dialog_button.text = "Continuar"
	dialog_button.custom_minimum_size = Vector2(200, 50)
	dialog_button.pressed.connect(_next_line)
	dialog_box.add_child(dialog_button)

	# menu button, top right (hidden while another panel is open)
	menu_button = Button.new()
	menu_button.text = "Menu"
	menu_button.custom_minimum_size = Vector2(140, 56)
	menu_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	menu_button.offset_left = -160
	menu_button.offset_right = -20
	menu_button.offset_top = 20
	menu_button.offset_bottom = 76
	menu_button.pressed.connect(func(): menu_requested.emit())
	add_child(menu_button)

	# pause menu (Pokémon, Mochila, Treinador, Salvar, Sair)
	menu = GameMenu.new()
	add_child(menu)

	# battle screen: covers everything while a battle runs
	battle = BattleScreen.new()
	add_child(battle)

	# shop panel, centered
	shop_panel = PanelContainer.new()
	shop_panel.visible = false
	shop_panel.set_anchors_preset(Control.PRESET_CENTER)
	shop_panel.offset_left = -320
	shop_panel.offset_right = 320
	shop_panel.offset_top = -260
	shop_panel.offset_bottom = 260
	add_child(shop_panel)
	var shop_box := VBoxContainer.new()
	shop_panel.add_child(shop_box)
	shop_title = Label.new()
	shop_title.add_theme_font_size_override("font_size", 26)
	shop_box.add_child(shop_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	shop_box.add_child(scroll)
	shop_list = VBoxContainer.new()
	shop_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(shop_list)
	var close := Button.new()
	close.text = "Sair da loja"
	close.custom_minimum_size = Vector2(200, 50)
	close.pressed.connect(_close_shop)
	shop_box.add_child(close)


# ---------- public API ----------

func is_open() -> bool:
	return dialog_panel.visible or shop_panel.visible or menu.visible or battle.visible


func close_shop() -> void:
	shop_panel.visible = false


func menu_open() -> bool:
	return menu.visible


func open_menu(state: Dictionary, on_save: Callable) -> void:
	prompt_button.visible = false
	menu.open(state, on_save)
	menu_button.visible = false


func close_menu() -> void:
	menu.close()
	menu_button.visible = true


func show_message(text: String, seconds := 2.5) -> void:
	message_label.text = text
	get_tree().create_timer(seconds).timeout.connect(func():
		if message_label.text == text:
			message_label.text = ""
	)


func set_money(amount: int) -> void:
	money_label.text = "Dinheiro: %d" % amount


func set_prompt_callback(callback: Callable) -> void:
	_prompt_callback = callback


## Called every frame by main: shows the talk button when someone is near,
## and the menu button when no panel is open.
func set_prompt(visible_now: bool) -> void:
	prompt_button.visible = visible_now and not is_open()
	menu_button.visible = not is_open()


## lines: Array of strings. done: Callable run after the last line (or invalid Callable).
func show_dialog(lines: Array, done: Callable) -> void:
	_dialog_lines = lines.duplicate()
	_dialog_done = done
	prompt_button.visible = false
	dialog_panel.visible = true
	_next_line()


## entries: Array of {id, label, disabled}. on_buy receives the id. on_close runs when the panel closes.
func show_shop(title: String, entries: Array, on_buy: Callable, on_close: Callable) -> void:
	shop_title.text = title
	_shop_on_close = on_close
	for child in shop_list.get_children():
		child.queue_free()
	for entry in entries:
		var button := Button.new()
		button.text = entry["label"]
		button.disabled = entry["disabled"]
		button.custom_minimum_size = Vector2(0, 48)
		button.pressed.connect(on_buy.bind(entry["id"]))
		shop_list.add_child(button)
	prompt_button.visible = false
	shop_panel.visible = true


var _shop_on_close: Callable


# ---------- internals ----------

func _next_line() -> void:
	if _dialog_lines.is_empty():
		dialog_panel.visible = false
		var done := _dialog_done
		_dialog_done = Callable()
		if done.is_valid():
			done.call()
		return
	dialog_label.text = str(_dialog_lines.pop_front())
	dialog_button.text = "Continuar" if not _dialog_lines.is_empty() else "Fechar"


func _close_shop() -> void:
	shop_panel.visible = false
	if _shop_on_close.is_valid():
		_shop_on_close.call()


func _on_prompt_pressed() -> void:
	if _prompt_callback.is_valid():
		_prompt_callback.call()
