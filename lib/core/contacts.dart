import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'util.dart';

/// Запомненное устройство: в избранном и/или привязанное ключом.
class Contact {
  Contact({
    required this.id,
    required this.fingerprint,
    required this.name,
    required this.os,
    required this.port,
    List<String> addresses = const [],
    this.favorite = false,
    this.key,
    this.autoAccept = false,
  }) : addresses = List.of(addresses);

  factory Contact.fromJson(Map<String, dynamic> json) => Contact(
        id: '${json['id']}',
        fingerprint: '${json['fp']}',
        name: cleanName('${json['name']}'),
        os: '${json['os']}',
        port: (json['port'] as num).toInt(),
        addresses: [for (final a in json['addresses'] as List) '$a'],
        favorite: json['favorite'] == true,
        key: json['key'] as String?,
        autoAccept: json['autoAccept'] == true,
      );

  final String id;
  String fingerprint;

  /// Настоящее имя, которое сообщает само устройство.
  String name;
  String os;
  int port;
  List<String> addresses;
  bool favorite;
  String? key;
  bool autoAccept;

  bool get linked => key != null;

  DeviceInfo get device => DeviceInfo(id: id, name: name, os: os);

  PeerTarget get target => PeerTarget(
      addresses: addresses,
      port: port,
      fingerprint: fingerprint,
      device: device);

  Map<String, dynamic> toJson() => {
        'id': id,
        'fp': fingerprint,
        'name': name,
        'os': os,
        'port': port,
        'addresses': addresses,
        'favorite': favorite,
        if (key != null) 'key': key,
        'autoAccept': autoAccept,
      };
}

class ContactBook extends ChangeNotifier {
  ContactBook(this.directory);

  final String directory;
  final List<Contact> all = [];
  Future<void> _queue = Future<void>.value();

  File get _file => File(joinPath(directory, 'contacts.json'));

  Future<void> load() async {
    try {
      final list = jsonDecode(await _file.readAsString()) as List;
      all
        ..clear()
        ..addAll(
            list.map((e) => Contact.fromJson(e as Map<String, dynamic>)));
    } on PathNotFoundException {
      // Ещё никого не запоминали.
    } catch (error) {
      debugPrint('Список устройств повреждён: $error');
    }
  }

  Contact? byId(String id) {
    for (final contact in all) {
      if (contact.id == id) return contact;
    }
    return null;
  }

  Contact? byFingerprint(String fingerprint) {
    for (final contact in all) {
      if (contact.fingerprint == fingerprint) return contact;
    }
    return null;
  }

  List<Contact> get favorites => [
        for (final contact in all)
          if (contact.favorite) contact
      ];

  void put(Contact contact) {
    all.removeWhere((c) => c.id == contact.id);
    all.add(contact);
    all.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    save();
  }

  void remove(Contact contact) {
    all.remove(contact);
    save();
  }

  void save() {
    final data = jsonEncode([for (final c in all) c.toJson()]);
    _queue = _queue
        .then((_) => writeAtomic(_file, data))
        .catchError((Object error) => debugPrint('Устройства: $error'));
    notifyListeners();
  }

  Future<void> flush() => _queue;
}
