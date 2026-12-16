class_name GameMenu
extends PanelContainer
## Start menu (opened with the Menu button, M or ESC):
## Pokémon (party), Mochila (bag with tabs), Treinador (trainer card), Salvar, Sair.
## Data comes in through open(state). Nothing here changes the game except through the callbacks.

const BAG_TABS := [["ball", "Pokébolas"], ["medicine", "Remédios"], ["misc", "Itens"]]

var _title: Label
var _body: VBoxContainer
var _state: Dictionary = {}
var _on_save: Callable


func _ready() -> void:
	set_anchors_preset(Control.PRESET_CENTER)
	offset_left = -340
	offset_right = 340
	offset_top = -280
	offset_bottom = 280
	visible = false

	var box := VBoxContainer.new()
	add_child(box)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 28)
	box.add_child(_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_body)


# ---------- public ----------

func open(state: Dictionary, on_save: Callable) -> void:
	_state = state
	_on_save = on_save
	visible = true
	_show_main()


func close() -> void:
	visible = false


# ---------- screens ----------

func _show_main() -> void:
	_set_title("Menu")
	_clear()
	_add_button("Pokémon", _show_party)
	_add_button("Mochila", func(): _show_bag("ball"))
	_add_button("Treinador", _show_trainer)
	_add_button("Salvar jogo", _save)
	_add_button("Fechar", close)
	_add_button("Sair do jogo", func(): get_tree().quit())


func _show_party() -> void:
	_set_title("Pokémon")
	_clear()
	var party: Array = _state.get("party", [])
	if party.is_empty():
		_add_text("Você ainda não tem Pokémon. Capture um na grama (em breve).")
	for p in party:
		_add_text("%s   Nv %d   HP %d/%d   [%s]" % [
			p.get("name", "???"), int(p.get("level", 1)),
			int(p.get("hp", 0)), int(p.get("max_hp", 0)),
			", ".join(p.get("types", [])),
		])
	_add_button("Voltar", _show_main)


func _show_bag(tab: String) -> void:
	_set_title("Mochila")
	_clear()

	var tabs := HBoxContainer.new()
	_body.add_child(tabs)
	for t in BAG_TABS:
		var b := Button.new()
		b.text = t[1]
		b.disabled = t[0] == tab
		b.pressed.connect(_show_bag.bind(t[0]))
		tabs.add_child(b)

	var catalog: Dictionary = _state.get("items", {})
	var inventory: Dictionary = _state.get("inventory", {})
	var shown := 0
	for item_id in inventory:
		var qty := int(inventory[item_id])
		if qty <= 0 or not catalog.has(item_id):
			continue
		var item: Dictionary = catalog[item_id]
		if item.get("category", "misc") != tab:
			continue
		_add_text("%s  x%d\n%s" % [item.get("name", item_id), qty, item.get("description", "")])
		shown += 1
	if shown == 0:
		_add_text("Nada nesta aba.")
	_add_button("Voltar", _show_main)


func _show_trainer() -> void:
	_set_title("Treinador")
	_clear()
	_add_text("Dinheiro: %d" % int(_state.get("money", 0)))
	var labels: Array = _state.get("badge_labels", [])
	_add_text("Insígnias: %d / %d" % [labels.size(), int(_state.get("badges_total", 8))])
	for label in labels:
		_add_text("  - %s" % label)
	_add_button("Voltar", _show_main)


func _save() -> void:
	if _on_save.is_valid():
		_on_save.call()
	_add_text("Jogo salvo.")


# ---------- helpers ----------

func _set_title(text: String) -> void:
	_title.text = text


func _clear() -> void:
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()


func _add_text(text: String) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 22)
	_body.add_child(label)


func _add_button(text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 52)
	b.pressed.connect(action)
	_body.add_child(b)
