//
// AUTO-GENERATED FILE, DO NOT MODIFY!
//
// @dart=2.18

// ignore_for_file: unused_element, unused_import
// ignore_for_file: always_put_required_named_parameters_first
// ignore_for_file: constant_identifier_names
// ignore_for_file: lines_longer_than_80_chars

part of openapi.api;

class PrescriptionPhoto {
  /// Returns a new [PrescriptionPhoto] instance.
  PrescriptionPhoto({
    required this.image,
  });

  final String? image;

  @override
  bool operator ==(Object other) => identical(this, other) || other is PrescriptionPhoto &&
    other.image == image;

  @override
  int get hashCode =>
    // ignore: unnecessary_parenthesis
    (image == null ? 0 : image!.hashCode);

  @override
  String toString() => 'PrescriptionPhoto[image=$image]';

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{};
    if (this.image != null) {
      json[r'image'] = this.image;
    } else {
      json[r'image'] = null;
    }
    return json;
  }

  /// Clones this instance of [PrescriptionPhoto] and returns a new one where some of the
  /// properties have changed.
  PrescriptionPhoto copyWith({
    String? image,
    bool imageSetToNull = false,
  }) => PrescriptionPhoto(
    image: imageSetToNull ? null : image ?? this.image,
  );

  /// Returns a new [PrescriptionPhoto] instance and imports its values from
  /// [value] if it's a [Map], null otherwise.
  // ignore: prefer_constructors_over_static_methods
  static PrescriptionPhoto? fromJson(dynamic value) {
    if (value is Map) {
      final json = value.cast<String, dynamic>();

      // Ensure that the map contains the required keys.
      // Note 1: the values aren't checked for validity beyond being non-null.
      // Note 2: this code is stripped in release mode!
      assert(() {
        assert(json.containsKey(r'image'), 'Required key "PrescriptionPhoto[image]" is missing from JSON.');
        return true;
      }());

      return PrescriptionPhoto(
        image: mapValueOfType<String>(json, r'image'),
      );
    }
    return null;
  }

  static List<PrescriptionPhoto> listFromJson(dynamic json, {bool growable = false,}) {
    final result = <PrescriptionPhoto>[];
    if (json is List && json.isNotEmpty) {
      for (final row in json) {
        final value = PrescriptionPhoto.fromJson(row);
        if (value != null) {
          result.add(value);
        }
      }
    }
    return result.toList(growable: growable);
  }

  static Map<String, PrescriptionPhoto> mapFromJson(dynamic json) {
    final map = <String, PrescriptionPhoto>{};
    if (json is Map && json.isNotEmpty) {
      json = json.cast<String, dynamic>(); // ignore: parameter_assignments
      for (final entry in json.entries) {
        final value = PrescriptionPhoto.fromJson(entry.value);
        if (value != null) {
          map[entry.key] = value;
        }
      }
    }
    return map;
  }

  // maps a json object with a list of PrescriptionPhoto-objects as value to a dart map
  static Map<String, List<PrescriptionPhoto>> mapListFromJson(dynamic json, {bool growable = false,}) {
    final map = <String, List<PrescriptionPhoto>>{};
    if (json is Map && json.isNotEmpty) {
      // ignore: parameter_assignments
      json = json.cast<String, dynamic>();
      for (final entry in json.entries) {
        map[entry.key] = PrescriptionPhoto.listFromJson(entry.value, growable: growable,);
      }
    }
    return map;
  }

  /// The list of required keys that must be present in a JSON.
  static const requiredKeys = <String>{
    'image',
  };
}

