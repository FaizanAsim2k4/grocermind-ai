from rest_framework.throttling import UserRateThrottle


class AIRateThrottle(UserRateThrottle):
    """Caps AI calls per user so a bug or a loop cannot run up the bill."""

    scope = "ai"
