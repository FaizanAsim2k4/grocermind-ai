from rest_framework.throttling import UserRateThrottle


class AIRateThrottle(UserRateThrottle):
    """Caps AI calls per user per hour so a bug or a loop cannot run up the bill."""

    scope = "ai"


class AIDailyThrottle(UserRateThrottle):
    """A second, daily cap per user."""

    scope = "ai_day"


AI_THROTTLES = [AIRateThrottle, AIDailyThrottle]
