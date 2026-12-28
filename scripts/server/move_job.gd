extends RefCounted

# One worker owns the simulation until the server joins its task. Scene,
# networking and UI objects must never be accessed from run().
const Sim = preload("../sim.gd")
const Soldiers = preload("../simulation/soldiers.gd")

var ctx: Sim.MoveCtx
var checkpoint: Dictionary
var result: Dictionary
var elapsed_us: int
var cancel := Semaphore.new()


static func start(board: Dictionary, positions: Dictionary) -> Sim.MoveCtx:
	var move := Sim.start_move(board)
	move.cache_rewinds = true
	move.ranks = Soldiers.new()
	move.ranks.setup(move,positions)
	move.idle_rulings = board.get("pause_after",true)
	return move


# Transfer the current context instead of duplicating every soldier frame.
# Rebind mutable unit dictionaries to the receiving side of the transfer.
func bind_board(board: Dictionary, publish: bool) -> void:
	for m: Sim.Mover in ctx.movers:
		var unit: Dictionary = board.units[m.id]
		if publish: unit.assign(m.u)
		m.u = unit
	ctx.wd.units = board.units
	ctx.wd.allies = board.allies
	ctx.wd.rulings = board.breakthroughs
	if ctx.wd.asks: ctx.orders = board.orders
	ctx.fought = board.fought


func run(board: Dictionary, positions: Dictionary) -> void:
	var start_time := Time.get_ticks_usec()
	if ctx==null: ctx = start(board,positions)
	ctx.cancel = cancel
	checkpoint = Sim.checkpoint(ctx)
	result = Sim.step_move(ctx,true) if ctx.wd.asks else Sim.step_pursuit(ctx,board)
	elapsed_us = Time.get_ticks_usec()-start_time
