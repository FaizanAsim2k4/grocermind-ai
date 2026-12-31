from django.db import migrations


def seed(apps, schema_editor):
    Category = apps.get_model("inventory", "Category")
    Category.objects.get_or_create(category_name="Cooked food")


class Migration(migrations.Migration):
    """Adds the app's tenth category, "Cooked food" (biryani, karahi, curry, daal, leftovers).
    Existing categories and items are not touched; a database that has it already is left alone."""

    dependencies = [("inventory", "0002_seed_categories")]
    operations = [migrations.RunPython(seed, migrations.RunPython.noop)]
