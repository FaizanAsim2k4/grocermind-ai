from rest_framework.exceptions import ValidationError

DEFAULT_LIMIT = 200
MAX_LIMIT = 500


def page_bounds(params):
    """(offset, limit) from ?offset= and ?limit=. A list that can grow never comes back whole.

    The answer stays a plain JSON list (so existing clients keep working); the total number of
    rows is sent in the X-Total-Count header.
    """
    out = []
    for key, default, high in (("offset", 0, 10**9), ("limit", DEFAULT_LIMIT, MAX_LIMIT)):
        raw = params.get(key)
        if raw in (None, ""):
            out.append(default)
            continue
        try:
            value = int(raw)
        except (TypeError, ValueError):
            raise ValidationError({key: ["Must be a whole number."]})
        if value < (1 if key == "limit" else 0) or value > high:
            raise ValidationError({key: [f"Must be between {1 if key == 'limit' else 0} and {high}."]})
        out.append(value)
    return out[0], out[1]
