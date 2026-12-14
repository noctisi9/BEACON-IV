class Device {
  Device({required this.id, required this.name, required this.address});

  final String id;
  String name;

  /// ip:port, e.g. 192.168.1.20:5555
  String address;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'address': address};

  factory Device.fromJson(Map<String, dynamic> j) => Device(
        id: j['id'] as String,
        name: j['name'] as String,
        address: j['address'] as String,
      );
}
