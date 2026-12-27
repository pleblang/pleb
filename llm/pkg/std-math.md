# `std/math`

IEEE-754 double-precision math functions and integer arithmetic utilities.

Verified laws (Lean 4.34.0 replayed): **10**

## Functions
- `func pi() float` — Mathematical constants.
- `func tau() float`
- `func half_pi() float`
- `func e() float`
- `func ln2() float`
- `func sqrt2() float`
- `func inf() float` — IEEE-754 special values.
- `func neg_inf() float`
- `func nan() float`
- `func float_to_bits(x: float) int` — Reinterprets a float as its unsigned 64-bit IEEE-754 bit pattern.
- `func bits_to_float(b: int) float` — Reinterprets a 64-bit integer bit pattern as an IEEE-754 float.
- `func from_int(n: int) float` — Converts an integer to the nearest IEEE-754 float.
- `func trunc_int(x: float) (int, err)` — Truncates a finite float toward zero to an integer, returning an error for NaN or +/-Inf.
- `func is_nan(x: float) bool` — Returns true when x is IEEE-754 NaN.
- `func is_inf(x: float) bool` — Returns true when x is +Inf or -Inf.
- `func is_finite(x: float) bool` — Returns true when x is neither NaN nor infinite.
- `func signbit(x: float) bool` — Returns true when the IEEE-754 sign bit of x is set (including -0.0).
- `func copysign(x: float, y: float) float` — Returns a float with the magnitude of x and the sign of y.
- `func abs_int(n: int) int` — Pure integer math helpers (law-verified).
- `func min_int(a: int, b: int) int`
- `func max_int(a: int, b: int) int`
- `func clamp_int(x: int, lo: int, hi: int) int`
- `func sign_int(n: int) int`
- `func abs(x: float) float` — Absolute value of a float (clears sign bit).
- `func min(a: float, b: float) float` — Minimum of two floats (propagating NaN).
- `func max(a: float, b: float) float` — Maximum of two floats (propagating NaN).
- `func clamp(x: float, lo: float, hi: float) float` — Clamps x into [lo, hi].
- `func trunc(x: float) float` — Truncates x toward zero.
- `func floor(x: float) float` — Largest integer <= x as float.
- `func ceil(x: float) float` — Smallest integer >= x as float.
- `func round(x: float) float` — Rounds x to nearest integer, ties away from zero.
- `func fmod(x: float, y: float) float` — Floating-point remainder of x / y.
- `func sqrt(x: float) float` — Double-precision square root using Newton-Raphson iterations from exact exponent seed.
- `func cbrt(x: float) float` — Cube root of x via Newton-Raphson.
- `func hypot(x: float, y: float) float` — Overflow-safe Euclidean distance sqrt(x^2 + y^2).
- `func exp(x: float) float` — Exponential function e^x using range reduction x = k*ln(2) + r, |r| <= ln(2)/2.
- `func ln(x: float) float` — Natural logarithm ln(x) using mantissa extraction + atanh series.
- `func log2(x: float) float` — Base-2 logarithm.
- `func log10(x: float) float` — Base-10 logarithm.
- `func pow(base: float, exponent: float) float` — Power function base^exponent.
- `func trig_reduce(x: float) (float, int)`
- `func sin_poly(r: float) float`
- `func cos_poly(r: float) float`
- `func sin(x: float) float` — Sine of x (radians).
- `func cos(x: float) float` — Cosine of x (radians).
- `func tan(x: float) float` — Tangent of x (radians).
- `func atan(x: float) float` — Arctangent in (-pi/2, pi/2) using double argument reduction + Taylor series.
- `func atan2(y: float, x: float) float` — Two-argument arctangent returning angle in [-pi, pi].
- `func asin(x: float) float` — Arcsine in [-pi/2, pi/2].
- `func acos(x: float) float` — Arccosine in [0, pi].

## Verified Laws
- `law abs_int_cases` (L405)
- `law abs_int_samples` (L417)
- `law abs_int_zero` (L425)
- `law min_int_comm` (L432)
- `law max_int_comm` (L449)
- `law min_plus_max_eq_sum` (L466)
- `law clamp_int_in_bounds` (L478)
- `law clamp_int_idempotent` (L502)
- `law sign_int_bounds` (L526)
- `law sign_times_abs_samples` (L543)
