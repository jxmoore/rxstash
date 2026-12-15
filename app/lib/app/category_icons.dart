import 'package:material_ui/material_ui.dart';
import 'package:rxstash/domain/category.dart';

/// Icons a category can use, by the `iconName` stored in the database.
///
/// Names are stable keys: add new ones freely, but don't rename or remove
/// any, or categories using them fall back to [fallbackCategoryIcon].
const Map<String, IconData> categoryIconChoices = {
  'medical_services': Icons.medical_services_outlined,
  'health_and_safety': Icons.health_and_safety_outlined,
  'visibility': Icons.visibility_outlined,
  'local_pharmacy': Icons.local_pharmacy_outlined,
  'medication': Icons.medication_outlined,
  'psychology': Icons.psychology_outlined,
  'receipt_long': Icons.receipt_long_outlined,
  'local_hospital': Icons.local_hospital_outlined,
  'healing': Icons.healing_outlined,
  'vaccines': Icons.vaccines_outlined,
  'monitor_heart': Icons.monitor_heart_outlined,
  'accessible': Icons.accessible_outlined,
  'hearing': Icons.hearing_outlined,
  'child_care': Icons.child_care_outlined,
  'pregnant_woman': Icons.pregnant_woman_outlined,
  'spa': Icons.spa_outlined,
  'fitness_center': Icons.fitness_center_outlined,
  'science': Icons.science_outlined,
  'pets': Icons.pets_outlined,
  'shopping_bag': Icons.shopping_bag_outlined,
};

/// Icon for categories with no (or an unknown) icon.
const IconData fallbackCategoryIcon = Icons.receipt_long_outlined;

/// The icon for [iconName], or [fallbackCategoryIcon].
IconData categoryIcon(String? iconName) =>
    categoryIconChoices[iconName] ?? fallbackCategoryIcon;

/// The icon of [category].
IconData categoryDefIcon(CategoryDef category) =>
    categoryIcon(category.iconName);
