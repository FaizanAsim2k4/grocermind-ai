from rest_framework.exceptions import NotFound, PermissionDenied
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import Notification


def _own(request, user_id):
    if request.user.id != user_id:
        raise PermissionDenied("You can only access your own notifications")


class NotificationListView(APIView):
    def get(self, request, user_id):
        _own(request, user_id)
        return Response(
            [
                {
                    "notification_id": n.id,
                    "type": n.type,
                    "message": n.message,
                    "is_read": n.is_read,
                    "created_at": n.created_at.isoformat(),
                }
                for n in Notification.objects.filter(user=request.user)[:100]
            ]
        )


class NotificationReadView(APIView):
    def patch(self, request, notification_id):
        updated = Notification.objects.filter(pk=notification_id, user=request.user).update(is_read=True)
        if not updated:
            raise NotFound("Notification not found")
        return Response({"message": "Marked as read"})


class NotificationClearView(APIView):
    def delete(self, request, user_id):
        _own(request, user_id)
        Notification.objects.filter(user=request.user).delete()
        return Response({"message": "All notifications cleared"})
