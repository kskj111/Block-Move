extends RefCounted

# Extra resistance provided by the closest supporting soldier.
const DEFAULT := 0.50
const RATINGS := {
	"Mudpeasants":0.20, "Levy Bowmen":0.25, "Levy Crossbowmen":0.25,
	"Levy Footmen":0.50, "Levy Shock Infantry":0.35, "Levy Spearmen":0.75,
	"Professional Defensive Infantry":1.00, "Elite Pikemen":1.25,
	"Lock Guard":1.00,
}

# Additional impact points cancelled against a mounted charge at full readiness.
const ANTI_CAVALRY := {"Levy Spearmen":6.0, "Quay Spears":6.0, "Hedge Spears":6.0, "Elite Pikemen":9.0}

static func anti_cavalry(label: String) -> float:
	return ANTI_CAVALRY.get(label,0.0)

static func rating(label: String) -> float:
	return RATINGS.get(label,DEFAULT)
