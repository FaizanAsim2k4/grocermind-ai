from django.db import transaction
from rest_framework import status
from rest_framework.exceptions import ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from .access import group_for_member
from .models import FamilyGroup, GroupMember, generate_invite_code


def member_payload(m):
    return {
        "user_id": m.user_id,
        "full_name": m.user.full_name or m.user.email,
        "role": m.role,
    }


def new_unique_code() -> str:
    for _ in range(10):
        code = generate_invite_code()
        if not FamilyGroup.objects.filter(invite_code=code).exists():
            return code
    raise ValidationError("Could not create an invite code, try again")


class GroupCreateView(APIView):
    def post(self, request):
        name = str(request.data.get("group_name", "")).strip()
        if not name:
            raise ValidationError({"group_name": ["This field is required."]})
        if len(name) > 100:
            raise ValidationError({"group_name": ["Too long (max 100)."]})
        fid = request.data.get("firestore_id") or None
        if fid and FamilyGroup.objects.filter(firestore_id=fid).exists():
            raise ValidationError({"firestore_id": ["Already linked."]})
        with transaction.atomic():
            group = FamilyGroup.objects.create(
                group_name=name,
                owner=request.user,
                invite_code=new_unique_code(),
                firestore_id=fid,
            )
            GroupMember.objects.create(group=group, user=request.user, role="admin")
        return Response(
            {"group_id": group.id, "invite_code": group.invite_code},
            status=status.HTTP_201_CREATED,
        )


class GroupJoinView(APIView):
    def post(self, request):
        code = str(request.data.get("invite_code", "")).upper().replace(" ", "").replace("-", "")
        group = FamilyGroup.objects.filter(invite_code=code).first()
        # Unknown and expired codes look the same on purpose (TC-22).
        if group is None or not group.invite_is_valid():
            return Response({"error": "Invalid invite code"}, status=status.HTTP_404_NOT_FOUND)
        GroupMember.objects.get_or_create(group=group, user=request.user)
        return Response({"group_id": group.id, "group_name": group.group_name})


class GroupDetailView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        members = group.members.select_related("user").order_by("joined_at")
        return Response(
            {
                "group_id": group.id,
                "group_name": group.group_name,
                "members": [member_payload(m) for m in members],
            }
        )


class GroupMembersView(APIView):
    def get(self, request, group_id):
        group = group_for_member(request.user, group_id)
        members = group.members.select_related("user").order_by("joined_at")
        return Response([member_payload(m) for m in members])
