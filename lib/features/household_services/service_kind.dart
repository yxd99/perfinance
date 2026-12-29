import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:perfinance/data/models/household_service.dart';

/// Tipo de servicio: cómo se llama, qué ícono lleva y qué nombre propone.
class ServiceKind {
  const ServiceKind(this.id, this.label, this.icon, {String? name}) : defaultName = name ?? label;

  final String id;
  final String label;
  final IconData icon;
  final String defaultName;
}

const serviceKinds = [
  ServiceKind('energia', 'Energía', CupertinoIcons.bolt),
  ServiceKind('agua', 'Agua', CupertinoIcons.drop),
  ServiceKind('gas', 'Gas', CupertinoIcons.flame, name: 'Gas natural'),
  ServiceKind('internet', 'Internet', CupertinoIcons.wifi),
  ServiceKind('celular', 'Celular', CupertinoIcons.device_phone_portrait),
  ServiceKind('television', 'Televisión', CupertinoIcons.tv),
  ServiceKind('aseo', 'Aseo', Icons.cleaning_services_outlined),
  ServiceKind('administracion', 'Admón.', CupertinoIcons.building_2_fill, name: 'Administración'),
  ServiceKind('arriendo', 'Arriendo', CupertinoIcons.house),
  ServiceKind(householdOtherKind, 'Otro', CupertinoIcons.plus_circle, name: ''),
];

/// Un tipo que la app no conoce se muestra como «Otro».
ServiceKind serviceKindOf(String id) =>
    serviceKinds.firstWhere((k) => k.id == id, orElse: () => serviceKinds.last);

const serviceFrequencyLabels = {
  'mensual': 'Cada mes',
  'bimestral': 'Cada 2 meses',
  'trimestral': 'Cada 3 meses',
  'semestral': 'Cada 6 meses',
  'anual': 'Cada año',
};
