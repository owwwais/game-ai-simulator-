extends RefCounted
## Base class for headless tests. Test files live in res://tests/test_*.gd,
## extend this script, and define methods starting with "test_".
##
## Example:
##   extends "res://tests/test_case.gd"
##   func test_addition() -> void:
##       assert_eq(1 + 1, 2)

var current_test: String = ""
var failures: Array[String] = []
var assertions: int = 0


## Called before every test method. Override to build fresh fixtures.
func before_each() -> void:
	pass


## Called after every test method. Override to free nodes and clean up.
func after_each() -> void:
	pass


func assert_true(condition: bool, msg: String = "") -> void:
	assertions += 1
	if not condition:
		_fail("expected true. %s" % msg)


func assert_false(condition: bool, msg: String = "") -> void:
	assertions += 1
	if condition:
		_fail("expected false. %s" % msg)


func assert_eq(actual: Variant, expected: Variant, msg: String = "") -> void:
	assertions += 1
	if not _same(actual, expected):
		_fail("expected <%s> but got <%s>. %s" % [str(expected), str(actual), msg])


func assert_ne(actual: Variant, unexpected: Variant, msg: String = "") -> void:
	assertions += 1
	if _same(actual, unexpected):
		_fail("did not expect <%s>. %s" % [str(actual), msg])


func assert_almost_eq(actual: float, expected: float, epsilon: float = 0.0001, msg: String = "") -> void:
	assertions += 1
	if absf(actual - expected) > epsilon:
		_fail("expected ~%s but got %s. %s" % [str(expected), str(actual), msg])


func assert_has(container: Variant, item: Variant, msg: String = "") -> void:
	assertions += 1
	var found := false
	if container is Dictionary:
		found = (container as Dictionary).has(item)
	elif container is Array:
		found = (container as Array).has(item)
	elif container is String:
		found = (container as String).contains(str(item))
	if not found:
		_fail("expected <%s> to contain <%s>. %s" % [str(container), str(item), msg])


func fail(msg: String) -> void:
	assertions += 1
	_fail(msg)


func _fail(msg: String) -> void:
	failures.append("%s: %s" % [current_test, msg])


## Type-safe equality: GDScript errors when comparing some mismatched types,
## so check types first. int and float are treated as comparable numbers.
func _same(a: Variant, b: Variant) -> bool:
	var ta := typeof(a)
	var tb := typeof(b)
	var numeric := [TYPE_INT, TYPE_FLOAT]
	if ta != tb and not (ta in numeric and tb in numeric):
		return false
	return a == b
