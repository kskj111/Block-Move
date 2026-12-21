extends RefCounted


# Consistent display formatting for floats across UI and logs: integers drop
# ".0", halves and tenths show one decimal, finer values show up to two.
static func fmt_num(v: float) -> String:
	if absf(v - roundf(v)) < 0.005:
		return str(int(roundf(v)))
	if absf(v * 10.0 - roundf(v * 10.0)) < 0.05:
		return "%.1f" % v
	return "%.2f" % v


# True when v is an int or float and neither NaN nor INF.
static func num_valid(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))
