from rest_framework.response import Response
from rest_framework.views import APIView


def user_payload(u):
    return {
        "user_id": u.id,
        "email": u.email,
        "full_name": u.full_name,
        "phone_number": u.phone_number,
    }


class SessionView(APIView):
    """Replaces register/login: Firebase handles those, so the app just calls
    this with its ID token and gets its profile (created on first call)."""

    def post(self, request):
        return Response(user_payload(request.user))

    def get(self, request):
        return Response(user_payload(request.user))

    def patch(self, request):
        u = request.user
        for field in ("full_name", "phone_number"):
            if field in request.data:
                setattr(u, field, str(request.data[field]).strip()[:150])
        u.save()
        return Response(user_payload(u))
