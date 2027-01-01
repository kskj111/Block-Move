extends RefCounted

const BONUS := {"Heavy Cavalry":5.0, "Light Cavalry":2.0, "Levy Shock Infantry":3.0, "Levy Footmen":1.0}
const BRACE_POINTS := 5.0
const DEPTH_SCALE := [0.0,0.5,0.8,1.0]
const STATES := ["Ordered", "Strained", "Disordered", "Disrupted", "Shattered"]


# Remove the common translation. A figure four diameters away from its
# assigned place contributes zero, without one straggler sinking the line.
static func integrity(points: PackedVector2Array, slots: PackedVector2Array, g: Dictionary, facing: float) -> int:
	if g.has("cells") or g.n < 2: return 100
	var offset := Vector2.ZERO
	for i in range(g.start,g.start+g.n):
		offset += points[i] - slots[i].rotated(facing)
	offset /= g.n
	var loss := 0.0
	var limit := maxf(8.0*g.r,0.001)
	for i in range(g.start,g.start+g.n):
		loss += minf(1.0,points[i].distance_to(offset+slots[i].rotated(facing))/limit)
	return clampi(roundi(100.0*(1.0-loss/g.n)),0,100)


static func condition(percent: int) -> int:
	if percent >= 90: return 0
	if percent >= 75: return 1
	if percent >= 50: return 2
	if percent >= 25: return 3
	return 4


static func opening(momentum: float, bonus: float, advancing: bool) -> Dictionary:
	return {"momentum":momentum, "bonus":bonus if advancing else 0.0,
		"impact":momentum+bonus if advancing else 0.0, "advancing":advancing}


# Only the opening category comparison consumes this reduction. Keep the
# original momentum, bonus and impact for physical resolution and the GM.
static func receive(start: Dictionary, brace: float, anti: float, readiness: float):
	if start.impact<=0 or brace<=0 or readiness<=0: return
	var scale := minf(1.0,readiness)
	var general := minf(start.impact,BRACE_POINTS*brace*scale)
	var mounted := minf(start.impact-general,maxf(0.0,anti)*scale)
	start.brace_block = general
	start.anti_block = mounted
	start.effective_impact = maxf(0.0,start.impact-general-mounted)


# A one-point lead adds half a percent to outgoing damage. Freeze the
# factor on the host so the GM preview uses the same cap as resolution.
static func integrity_factor(own: int, enemy: int) -> float:
	var cap := clampf(ProjectSettings.get_setting("combat/integrity_modifier_cap",0.5),0.0,1.0)
	return 1.0+clampf((own-enemy)/200.0,-cap,cap)


static func report(start: Dictionary, opposing: Dictionary, percent: int, contacts: Array,
		enemy_percent: int, legacy := false) -> Dictionary:
	var lead: float = start.get("effective_impact",start.impact) - opposing.get("effective_impact",opposing.impact)
	var band := condition(percent)
	var result := start.duplicate()
	result.integrity = percent
	result.condition = STATES[band]
	if legacy:
		result.formation = mini(0,1-band)
	else:
		result.integrity_scale = integrity_factor(percent,enemy_percent)
	result.charge = 3 if lead >= 20 else (2 if lead >= 10 else (1 if lead >= 5 else 0))
	# Contacts are counted on the receiving unit. Informational only.
	result.pressure = contacts[0]+2*(contacts[1]+contacts[2])+3*contacts[3]
	return result
