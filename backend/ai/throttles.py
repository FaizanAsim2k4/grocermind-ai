from rest_framework.throttling import SimpleRateThrottle, UserRateThrottle


class AIRateThrottle(UserRateThrottle):
    """Caps AI calls per user per hour so a bug or a loop cannot run up the bill."""

    scope = "ai"


class AIDailyThrottle(UserRateThrottle):
    """A second, daily cap per user."""

    scope = "ai_day"


class AIIPThrottle(SimpleRateThrottle):
    """Caps AI calls per client address, whoever is signed in."""

    scope = "ai_ip"

    def get_cache_key(self, request, view):
        return self.cache_format % {"scope": self.scope, "ident": self.get_ident(request)}


AI_THROTTLES = [AIRateThrottle, AIDailyThrottle, AIIPThrottle]
