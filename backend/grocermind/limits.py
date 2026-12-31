"""Limits and unit rules shared by the server (the app has the same numbers in
lib/models/grocery_item.dart; keep the two in step).

- A pantry holds at most MAX_PANTRY_ITEMS items. A pantry that is already bigger keeps its
  items, it just cannot add more.
- One item holds at most max_quantity(unit): 50 for pcs, kg, L, pack and dozen, and the same
  amount in the smaller unit for g and ml (50 kg = 50000 g, 50 L = 50000 ml).
- Low-stock defaults per unit and conversions between kg/g, L/ml and dozen/pcs live here too, so
  no other module keeps its own copy of the rule."""

MAX_PANTRY_ITEMS = 100
MAX_QUANTITY = 50
MAX_QUANTITY_SMALL_UNIT = 50_000  # g and ml
# Stored data from before the limits existed is read up to this value, never zeroed.
LEGACY_MAX_QUANTITY = 99_999

PANTRY_FULL_MESSAGE = (
    f"Your pantry is full ({MAX_PANTRY_ITEMS} items). Remove an item to add a new one."
)

COOKED_CATEGORY = "Cooked food"

_ALIASES = {"litre": "L", "liter": "L", "l": "L", "pieces": "pcs", "piece": "pcs", "packet": "pack"}

# unit -> (family, how many of the family's base unit it is)
_FAMILY = {
    "kg": ("mass", 1000.0),
    "g": ("mass", 1.0),
    "L": ("volume", 1000.0),
    "ml": ("volume", 1.0),
    "dozen": ("count", 12.0),
    "pcs": ("count", 1.0),
}


def canonical_unit(unit):
    unit = str(unit or "").strip()
    return _ALIASES.get(unit.lower(), unit)


def max_quantity(unit):
    """Largest quantity one item may have in [unit]."""
    return MAX_QUANTITY_SMALL_UNIT if canonical_unit(unit) in ("g", "ml") else MAX_QUANTITY


def quantity_limit_message(unit):
    unit = canonical_unit(unit) or "pcs"
    top = max_quantity(unit)
    return f"Quantity can be at most {top:g} {unit}."


def convert(quantity, from_unit, to_unit):
    """[quantity] expressed in [to_unit], or None when the units cannot be compared
    (pack versus litres, an unknown unit...)."""
    a, b = canonical_unit(from_unit), canonical_unit(to_unit)
    if a == b:
        return quantity
    fa, fb = _FAMILY.get(a), _FAMILY.get(b)
    if fa is None or fb is None or fa[0] != fb[0]:
        return None
    return quantity * fa[1] / fb[1]


def default_low_stock(unit):
    """Default "low at or below" level when the user set none: kg, L and dozen 0.5;
    g and ml 250; everything else 1."""
    unit = canonical_unit(unit)
    if unit in ("kg", "L", "dozen"):
        return 0.5
    if unit in ("g", "ml"):
        return 250.0
    return 1.0
