from django.contrib.auth.models import AbstractUser
from django.db import models


class User(AbstractUser):
    """Table 1: users. Identity comes from Firebase Auth (firebase_uid)."""

    firebase_uid = models.CharField(max_length=128, unique=True)
    full_name = models.CharField(max_length=150, blank=True)
    phone_number = models.CharField(max_length=30, blank=True)

    class Meta:
        db_table = "users"
