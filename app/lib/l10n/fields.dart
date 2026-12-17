enum SettingTextRole { label, help }

typedef _LocalizedText = ({String en, String de, String fr, String es});

// Match by setting identifier so changes to the server's wording do not
// change which settings have client-owned text.
const _settings = <String, ({_LocalizedText label, _LocalizedText help})>{
  'default_nozzle_volume_type': (
    label: (
      en: 'Preset nozzle flow class',
      de: 'Voreingestellte Durchflussklasse',
      fr: 'Classe de débit prédéfinie',
      es: 'Clase de caudal preconfigurada',
    ),
    help: (
      en: 'Sets the starting flow class for each extruder on this machine.',
      de: 'Legt die anfängliche Durchflussklasse der einzelnen Extruder fest.',
      fr: 'Fixe la classe de débit initiale de chaque extrudeur de la machine.',
      es: 'Fija la clase de caudal inicial de cada extrusor de la máquina.',
    ),
  ),
  'extruder_ams_count': (
    label: (
      en: 'Connected AMS units by extruder',
      de: 'AMS-Anschlüsse je Extruder',
      fr: 'AMS raccordés par extrudeur',
      es: 'Unidades AMS conectadas por extrusor',
    ),
    help: (
      en: 'Records how many AMS units feed each extruder.',
      de: 'Gibt an, wie viele AMS-Geräte jeden Extruder versorgen.',
      fr: 'Indique combien de systèmes AMS alimentent chaque extrudeur.',
      es: 'Indica cuántas unidades AMS alimentan cada extrusor.',
    ),
  ),
  'extruder_nozzle_stats': (
    label: (
      en: 'Nozzle inventory',
      de: 'Düsenbestand',
      fr: 'Inventaire des buses',
      es: 'Inventario de boquillas',
    ),
    help: (
      en: 'Lists how many nozzles of each flow class an extruder has.',
      de: 'Zeigt den Düsenbestand pro Extruder nach Durchflussklasse.',
      fr: 'Détaille les buses de chaque extrudeur par classe de débit.',
      es: 'Detalla las boquillas de cada extrusor por clase de caudal.',
    ),
  ),
  'extruder_type': (
    label: (
      en: 'Extruder drive layout',
      de: 'Bauart des Filamentantriebs',
      fr: 'Mécanisme d’entraînement du filament',
      es: 'Sistema de arrastre del filamento',
    ),
    help: (
      en:
          'Use Direct Drive when the motor feeds the hotend directly, '
          'or Bowden when it feeds through a tube. The pressure advance '
          'test uses this choice to pick a starting value.',
      de:
          'Wähle Direktantrieb, wenn der Motor das Filament direkt ins '
          'Hotend schiebt, oder Bowden bei einem Förderschlauch. Der Test '
          'für Pressure Advance bestimmt daraus seinen Startwert.',
      fr:
          'Choisissez l’entraînement direct si le moteur alimente la tête '
          'chauffante sans tube de guidage, ou Bowden si le filament passe '
          'par un tube. Le test de compensation de pression en déduit '
          'sa valeur de départ.',
      es:
          'Elige extrusión directa si el motor alimenta el cabezal caliente '
          'directamente, o Bowden si el filamento llega por un tubo. '
          'La prueba de avance de presión toma de ahí su valor inicial.',
    ),
  ),
  'extruder_variant_list': (
    label: (
      en: 'Available extruder configurations',
      de: 'Verfügbare Extruderausführungen',
      fr: 'Configurations d’extrudeur disponibles',
      es: 'Configuraciones de extrusor disponibles',
    ),
    help: (
      en: 'Lists the extruder configurations the machine supports.',
      de: 'Führt die Extruderausführungen auf, die dieser Drucker unterstützt.',
      fr: 'Recense les configurations d’extrudeur prises en charge.',
      es: 'Enumera las configuraciones de extrusor admitidas por la máquina.',
    ),
  ),
  'filament_dev_value_count': (
    label: (
      en: 'Stored values by filament',
      de: 'Gespeicherte Einträge je Filament',
      fr: 'Valeurs enregistrées par filament',
      es: 'Valores guardados por filamento',
    ),
    help: (
      en: 'Counts the values stored for each filament in variable-length settings.',
      de: 'Zählt die Einträge je Filament in Einstellungen mit variabler Länge.',
      fr: 'Compte les valeurs de chaque filament dans les réglages à longueur variable.',
      es: 'Cuenta los valores de cada filamento en los ajustes de longitud variable.',
    ),
  ),
  'filament_extruder_variant': (
    label: (
      en: 'Extruder configuration for each filament',
      de: 'Extruderausführung je Filament',
      fr: 'Configuration d’extrudeur par filament',
      es: 'Configuración de extrusor por filamento',
    ),
    help: (
      en: 'Identifies which extruder configuration is assigned to each filament.',
      de: 'Zeigt, welche Extruderausführung jedem Filament zugewiesen ist.',
      fr: 'Indique la configuration d’extrudeur attribuée à chaque filament.',
      es: 'Indica qué configuración de extrusor corresponde a cada filamento.',
    ),
  ),
  'filament_map_2': (
    label: (
      en: 'Filament slots for multi-nozzle setups',
      de: 'Filamentplätze bei mehreren Düsen',
      fr: 'Emplacements de filament avec plusieurs buses',
      es: 'Ranuras de filamento para varias boquillas',
    ),
    help: (
      en: 'Each extruder and nozzle flow class together identify a filament slot.',
      de: 'Extruder und Düsen-Durchflussklasse bestimmen gemeinsam den Filamentplatz.',
      fr:
          'L’extrudeur et la classe de débit de la buse déterminent ensemble '
          'l’emplacement du filament.',
      es:
          'El extrusor y la clase de caudal de la boquilla determinan juntos '
          'la ranura del filamento.',
    ),
  ),
  'filament_map_mode': (
    label: (
      en: 'Filament assignment method',
      de: 'Verfahren zur Filamentverteilung',
      fr: 'Méthode d’attribution des filaments',
      es: 'Método de reparto de filamentos',
    ),
    help: (
      en: 'Controls how filament slots are chosen on this plate.',
      de: 'Legt fest, wie die Filamentplätze auf dieser Druckplatte gewählt werden.',
      fr: 'Détermine comment les emplacements sont choisis pour ce plateau.',
      es: 'Determina cómo se eligen las ranuras de filamento para esta placa.',
    ),
  ),
  'filament_self_index': (
    label: (
      en: 'Slot number for this filament',
      de: 'Platznummer dieses Filaments',
      fr: 'Numéro d’emplacement de ce filament',
      es: 'Número de ranura de este filamento',
    ),
    help: (
      en: 'Identifies where the filament appears in the project’s filament list.',
      de: 'Gibt die Position des Materials in der Filamentliste des Projekts an.',
      fr: 'Précise la position du filament dans la liste du projet.',
      es: 'Indica la posición del filamento en la lista del proyecto.',
    ),
  ),
  'fins_extrude_safe_temp': (
    label: (
      en: 'Hotend target for printing fins',
      de: 'Düsentemperatur beim Drucken von Rippen',
      fr: 'Température cible pour imprimer les ailettes',
      es: 'Temperatura objetivo para imprimir aletas',
    ),
    help: (
      en:
          'A fin-printing routine can read fins_extrude_safe_temp in its '
          'G-code. Give it a temperature for this material or leave it at 0 '
          'to keep the setting inactive.',
      de:
          'Eine Druckroutine für Rippen kann fins_extrude_safe_temp im '
          'G-Code abfragen. Gib dafür eine Temperatur für dieses Material '
          'ein oder lass die Einstellung mit 0 inaktiv.',
      fr:
          'Le G-code d’une routine d’impression d’ailettes peut consulter '
          'fins_extrude_safe_temp. Indiquez une température pour ce matériau '
          'ou laissez la valeur à 0 pour garder le réglage inactif.',
      es:
          'El código G de una rutina de impresión de aletas puede consultar '
          'fins_extrude_safe_temp. Indica una temperatura para este material '
          'o deja el valor en 0 para mantener el ajuste inactivo.',
    ),
  ),
  'head_wrap_detect_zone': (
    label: (
      en: 'Area for nozzle buildup checks',
      de: 'Prüfbereich für Ablagerungen an der Düse',
      fr: 'Zone de contrôle des dépôts sur la buse',
      es: 'Zona de comprobación de residuos en la boquilla',
    ),
    help: (
      en: 'Marks the area of the build plate used for buildup detection.',
      de: 'Markiert den Bereich des Druckbetts, den die Erkennung nutzt.',
      fr: 'Délimite la partie du plateau utilisée pour détecter les dépôts.',
      es: 'Delimita la parte de la placa que se usa para detectar residuos.',
    ),
  ),
  'master_extruder_id': (
    label: (
      en: 'Fallback extruder for filament',
      de: 'Ersatzzuordnung für Filament',
      fr: 'Extrudeur de repli pour le filament',
      es: 'Extrusor de reserva para el filamento',
    ),
    help: (
      en: 'Selects which extruder gets a filament when it has no other assignment.',
      de: 'Bestimmt den Extruder für Filamente ohne eigene Zuordnung.',
      fr: 'Désigne l’extrudeur à utiliser si le filament n’a pas d’affectation.',
      es: 'Selecciona el extrusor cuando el filamento no tiene otra asignación.',
    ),
  ),
  'nozzle_volume_type': (
    label: (
      en: 'Nozzle flow class',
      de: 'Durchflussklasse der Düse',
      fr: 'Classe de débit de la buse',
      es: 'Clase de caudal de la boquilla',
    ),
    help: (
      en: 'Specifies the nozzle flow class in use for each extruder.',
      de: 'Gibt an, welche Durchflussklasse jeder Extruder verwendet.',
      fr: 'Précise la classe de débit utilisée par chaque extrudeur.',
      es: 'Indica la clase de caudal que usa cada extrusor.',
    ),
  ),
  'physical_extruder_map': (
    label: (
      en: 'Extruder hardware assignments',
      de: 'Zuordnung zu eingebauten Extrudern',
      fr: 'Attribution des extrudeurs physiques',
      es: 'Asignación de extrusores instalados',
    ),
    help: (
      en: 'Links the extruder numbers in the project to the installed hardware.',
      de: 'Verknüpft die Extrudernummern im Projekt mit den eingebauten Extrudern.',
      fr: 'Relie les numéros d’extrudeur du projet aux composants installés.',
      es: 'Vincula los números de extrusor del proyecto con el hardware instalado.',
    ),
  ),
  'print_extruder_id': (
    label: (
      en: 'Job extruder numbers',
      de: 'Extrudernummern im Auftrag',
      fr: 'Numéros d’extrudeur de la tâche',
      es: 'Números de extrusor del trabajo',
    ),
    help: (
      en: 'The print job uses these numbers to refer to its extruders.',
      de: 'Der Druckauftrag verwendet diese Nummern, um Extruder anzusprechen.',
      fr: 'La tâche identifie les extrudeurs à l’aide de ces numéros.',
      es: 'El trabajo identifica sus extrusores mediante estos números.',
    ),
  ),
  'print_extruder_variant': (
    label: (
      en: 'Extruder configurations for this job',
      de: 'Extruderausführungen im Auftrag',
      fr: 'Configurations d’extrudeur pour cette tâche',
      es: 'Configuraciones de extrusor para este trabajo',
    ),
    help: (
      en: 'Records the extruder configurations selected for this print job.',
      de: 'Hält fest, welche Extruderausführungen für den Auftrag gewählt wurden.',
      fr: 'Consigne les configurations d’extrudeur retenues pour cette tâche.',
      es: 'Registra las configuraciones de extrusor elegidas para el trabajo.',
    ),
  ),
  'printer_extruder_id': (
    label: (
      en: 'Machine extruder numbers',
      de: 'Extrudernummern am Drucker',
      fr: 'Numéros d’extrudeur de la machine',
      es: 'Números de extrusor de la máquina',
    ),
    help: (
      en: 'Identifies each extruder in the machine profile.',
      de: 'Kennzeichnet die einzelnen Extruder im Maschinenprofil.',
      fr: 'Repère chaque extrudeur dans le profil de la machine.',
      es: 'Identifica cada extrusor en el perfil de la máquina.',
    ),
  ),
  'printer_extruder_variant': (
    label: (
      en: 'Machine extruder configurations',
      de: 'Extruderausführungen am Drucker',
      fr: 'Configurations d’extrudeur de la machine',
      es: 'Configuraciones de extrusor de la máquina',
    ),
    help: (
      en: 'Records the extruder hardware configured in the machine profile.',
      de: 'Hält fest, welche Extruder im Maschinenprofil eingerichtet sind.',
      fr: 'Consigne les extrudeurs configurés dans le profil de la machine.',
      es: 'Registra los extrusores configurados en el perfil de la máquina.',
    ),
  ),
};

String? settingTextOverride(String language, String key, SettingTextRole role) {
  final setting = _settings[key];
  if (setting == null) return null;
  final text = switch (role) {
    SettingTextRole.label => setting.label,
    SettingTextRole.help => setting.help,
  };
  return switch (language) {
    'de' => text.de,
    'fr' => text.fr,
    'es' => text.es,
    _ => text.en,
  };
}
