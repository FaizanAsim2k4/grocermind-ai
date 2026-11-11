from .models import Notification


def notify_group(group, type_, message, item=None):
    """One notification row per member of the group."""
    Notification.objects.bulk_create(
        [
            Notification(user_id=m.user_id, group=group, item=item, type=type_, message=message)
            for m in group.members.all()
        ]
    )
