from django.db import migrations

CATEGORIES = [
    "Dairy", "Produce", "Meat and fish", "Bakery", "Pantry",
    "Beverages", "Snacks", "Household", "Other",
]


def seed(apps, schema_editor):
    Category = apps.get_model("inventory", "Category")
    for name in CATEGORIES:
        Category.objects.get_or_create(category_name=name)


class Migration(migrations.Migration):
    """The app's nine categories, so a fresh (hosted) database already has them.
    A database that has them already is left alone."""

    dependencies = [("inventory", "0001_initial")]
    operations = [migrations.RunPython(seed, migrations.RunPython.noop)]
