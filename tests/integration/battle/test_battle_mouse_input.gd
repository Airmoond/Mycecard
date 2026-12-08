extends GdUnitTestSuite

const Fixture = preload("res://tests/fixtures/battle_fixture.gd")
const OVERPOWER = preload("res://cards/data/overpower.tres")
const BATTLE_SCENE = preload("res://battle/battle.tscn")


func test_clicks_play_affordable_card_reject_expensive_card_and_end_turn() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 720)
	var view := BATTLE_SCENE.instantiate() as BattleView
	viewport.add_child(view)
	var runner := scene_runner(auto_free(viewport))
	var controller := view.get_controller()
	controller.configure_context("mouse-battle", "mouse-node", Fixture.rng())
	assert_bool(controller.start_battle(Fixture.CRAWLER, Fixture.PLAYER, [Fixture.STRIKE, OVERPOWER], 50, 50)).is_true()
	await runner.await_input_processed()
	var state := controller.battle_state
	var strike := Fixture.find_card(state, Fixture.STRIKE)
	var expensive := Fixture.find_card(state, OVERPOWER)
	var clicked: Array[CardInstance] = []
	view.card_selected.connect(func(card: CardInstance) -> void: clicked.append(card))

	await _click(runner, view.hand_area.card_view(strike))
	assert_array(clicked).is_equal([strike])
	assert_int(state.current_available_energy).is_equal(2)
	assert_int(state.enemy_state.current_health).is_equal(24)
	assert_array(state.hand).is_equal([expensive])
	assert_array(state.discard_pile).is_equal([strike])

	var expensive_view := view.hand_area.card_view(expensive)
	assert_bool(expensive_view.modulate != Color.WHITE).is_true()
	await _click(runner, expensive_view)
	assert_array(clicked).is_equal([strike, expensive])
	assert_int(state.current_available_energy).is_equal(2)
	assert_int(state.enemy_state.current_health).is_equal(24)
	assert_array(state.hand).is_equal([expensive])
	assert_array(state.discard_pile).is_equal([strike])

	assert_bool(view.end_turn_button.disabled).is_false()
	await _click(runner, view.end_turn_button)
	assert_int(state.player_state.current_health).is_equal(42)
	assert_int(state.current_turn_number).is_equal(2)
	assert_int(state.current_phase).is_equal(BattleState.BattlePhase.PLAYER_TURN)
	assert_int(state.current_available_energy).is_equal(3)
	assert_bool(state.is_invalid_battle()).is_false()


func _click(runner: GdUnitSceneRunner, control: Control) -> void:
	# GdUnit4 6.2 routes mouse simulation through the OS window. Feed the same
	# input events to the runner's viewport so headless runs still use GUI hit testing.
	var viewport := runner.scene() as SubViewport
	var center := control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = center
	motion.global_position = center
	viewport.push_input(motion, true)
	for pressed: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = center
		click.global_position = center
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		viewport.push_input(click, true)
	await runner.await_input_processed()
