extends RefCounted

# Scores how well this machine would host, out of 100, by timing the simulation it would have to run.

const Sim = preload("res://scripts/sim.gd")

const WARM_UP := 40
const STEPS := 60
# Milliseconds a simulation step takes on a machine worth full marks.
const FAST_STEP := 2.0
const ENOUGH_CORES := 6.0
const ENOUGH_MEMORY := 8.0e9
const SMALL_MEMORY := 0.8
const SHARED_GRAPHICS := 0.75

var _thread := Thread.new()
var _score := -1.0


func measure() -> void:
	if _score < 0.0 and not _thread.is_started():
		_thread.start(_time_steps, Thread.PRIORITY_NORMAL)


# The score, or -1 while it is still being measured.
func score() -> float:
	if _thread.is_started() and not _thread.is_alive():
		_score = _thread.wait_to_finish()
		_score *= minf(1.0, OS.get_processor_count() / ENOUGH_CORES)
		if OS.get_memory_info()["physical"] < ENOUGH_MEMORY:
			_score *= SMALL_MEMORY
		if RenderingServer.get_video_adapter_type() == RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU:
			_score *= SHARED_GRAPHICS
	return _score


func stop() -> void:
	if _thread.is_started():
		_thread.wait_to_finish()


static func _time_steps() -> float:
	var sim := Sim.new(1)
	for i in WARM_UP:
		sim.step()
	var start := Time.get_ticks_usec()
	for i in STEPS:
		sim.step()
	var step := (Time.get_ticks_usec() - start) / 1000.0 / STEPS
	return 100.0 * minf(1.0, FAST_STEP / step)
