const preferencesStrings = <String, List<String>>{
  'Settings': ['Einstellungen', 'Paramètres', 'Ajustes'],
  'Language': ['Sprache', 'Langue', 'Idioma'],
  'Info': ['Info', 'Infos', 'Información'],
  'Device language': [
    'Gerätesprache',
    'Langue de l’appareil',
    'Idioma del dispositivo',
  ],
  'Interface language': [
    'Sprache der Oberfläche',
    'Langue de l’interface',
    'Idioma de la interfaz',
  ],
  'Could not save your language choice.': [
    'Die Sprachwahl konnte nicht gespeichert werden.',
    'Impossible d’enregistrer la langue choisie.',
    'No se pudo guardar el idioma elegido.',
  ],
  'Slicing engine': [
    'Slicing-Engine',
    'Moteur de découpe',
    'Motor de laminado',
  ],
  'Thank you to the OrcaSlicer community for building the open-source slicing engine and sharing printer profiles, translations and expertise.': [
    'Vielen Dank an die OrcaSlicer-Community für die Entwicklung der quelloffenen Slicing-Engine und für die Druckerprofile, Übersetzungen und das geteilte Fachwissen.',
    'Merci à la communauté OrcaSlicer de développer ce moteur de découpe libre et de partager ses profils d’imprimante, ses traductions et son savoir-faire.',
    'Gracias a la comunidad de OrcaSlicer por crear el motor de laminado de código abierto y compartir perfiles de impresora, traducciones y conocimientos.',
  ],
  'Mobile Slicer is an independent project. It is not an official product of OrcaSlicer or Bambu Lab.': [
    'Mobile Slicer ist ein unabhängiges Projekt und kein offizielles Produkt von OrcaSlicer oder Bambu Lab.',
    'Mobile Slicer est un projet indépendant. Ce n’est pas un produit officiel d’OrcaSlicer ou de Bambu Lab.',
    'Mobile Slicer es un proyecto independiente. No es un producto oficial de OrcaSlicer ni de Bambu Lab.',
  ],
  'Open-source licenses': [
    'Open-Source-Lizenzen',
    'Licences open source',
    'Licencias de código abierto',
  ],
  'About Mobile Slicer': [
    'Über Mobile Slicer',
    'À propos de Mobile Slicer',
    'Acerca de Mobile Slicer',
  ],
  'Close': ['Schließen', 'Fermer', 'Cerrar'],
  'Cancel': ['Abbrechen', 'Annuler', 'Cancelar'],
  'Save': ['Speichern', 'Enregistrer', 'Guardar'],
  'Reset': ['Zurücksetzen', 'Réinitialiser', 'Restablecer'],
  'Delete': ['Löschen', 'Supprimer', 'Eliminar'],
  'Apply': ['Anwenden', 'Appliquer', 'Aplicar'],
  'Confirm': ['Bestätigen', 'Confirmer', 'Confirmar'],
  'Slicing server': [
    'Slicing-Server',
    'Serveur de découpe',
    'Servidor de laminado',
  ],
  'When you use a self-hosted slicing server, Mobile Slicer sends models and print settings to that server for slicing.': [
    'Wenn du einen selbst gehosteten Slicing-Server verwendest, sendet Mobile Slicer Modelle und Druckeinstellungen zum Slicen an diesen Server.',
    'Si vous utilisez un serveur de découpe auto-hébergé, Mobile Slicer lui envoie les modèles et les paramètres d’impression pour les découper.',
    'Si usas un servidor de laminado propio, Mobile Slicer le envía los modelos y los ajustes de impresión para laminarlos.',
  ],
  'On iPad, the server is required and also handles workspace imports, model editing and project operations.': [
    'Auf dem iPad ist der Server erforderlich. Er verarbeitet auch Importe in den Arbeitsbereich, Modellbearbeitungen und Projektvorgänge.',
    'Sur iPad, le serveur est obligatoire. Il gère aussi les importations dans l’espace de travail, la modification des modèles et les opérations sur les projets.',
    'En iPad, el servidor es obligatorio. También gestiona las importaciones al espacio de trabajo, la edición de modelos y las operaciones con proyectos.',
  ],
  'Slicing runs on this iPad by default. When you select a server, it also handles model imports, editing and project operations.': [
    'Das Slicing läuft standardmäßig auf diesem iPad. Ein ausgewählter Server verarbeitet auch Modellimporte, Bearbeitungen und Projektvorgänge.',
    'Par défaut, la découpe s’effectue sur cet iPad. Si vous choisissez un serveur, il gère aussi l’importation et la modification des modèles ainsi que les opérations sur les projets.',
    'De forma predeterminada, el laminado se realiza en este iPad. Si seleccionas un servidor, también se encarga de importar y editar modelos y de las operaciones con proyectos.',
  ],
  'Use on-device slicing': [
    'Auf diesem Gerät slicen',
    'Découper sur cet appareil',
    'Laminar en este dispositivo',
  ],
  'On-device slicing is unavailable in this build.': [
    'Diese App-Version unterstützt kein Slicing auf dem Gerät.',
    'Cette version ne propose pas la découpe sur l’appareil.',
    'Esta versión no permite laminar en el dispositivo.',
  ],
  'Use a self-hosted slicing server': [
    'Selbst gehosteten Slicing-Server verwenden',
    'Utiliser un serveur de découpe auto-hébergé',
    'Usar un servidor de laminado propio',
  ],
  'Server URL': ['Server-URL', 'URL du serveur', 'URL del servidor'],
  'Access token': ['Zugriffstoken', 'Jeton d’accès', 'Token de acceso'],
  'Saved token is kept if left blank': [
    'Leer lassen, um den gespeicherten Token zu behalten',
    'Laissez vide pour conserver le jeton enregistré',
    'Deja el campo vacío para conservar el token guardado',
  ],
  'Allow unencrypted HTTP to a local IP': [
    'Unverschlüsseltes HTTP für eine lokale IP erlauben',
    'Autoriser HTTP sans chiffrement vers une IP locale',
    'Permitir HTTP sin cifrar para una IP local',
  ],
  'HTTP sends the token, models and settings without encryption. Use a private IPv4 or loopback address.': [
    'HTTP sendet den Token, Modelle und Einstellungen unverschlüsselt. Verwende eine private IPv4- oder Loopback-Adresse.',
    'HTTP envoie le jeton, les modèles et les paramètres sans chiffrement. Utilisez une adresse IPv4 privée ou une adresse de bouclage.',
    'HTTP envía el token, los modelos y los ajustes sin cifrar. Usa una dirección IPv4 privada o de bucle invertido.',
  ],
  'Forget server': [
    'Server entfernen',
    'Oublier le serveur',
    'Olvidar el servidor',
  ],
  'Test connection': [
    'Verbindung testen',
    'Tester la connexion',
    'Probar conexión',
  ],
  'Enter an HTTPS origin with the host and optional port.': [
    'Gib eine HTTPS-Adresse mit Host und optionalem Port ein.',
    'Saisissez une adresse HTTPS avec un hôte et, si nécessaire, un port.',
    'Introduce una dirección HTTPS con el host y, si hace falta, el puerto.',
  ],
  'Enter an HTTPS origin or an HTTP origin with a private IPv4 or loopback address.': [
    'Gib eine HTTPS-Adresse oder eine HTTP-Adresse mit privater IPv4- oder Loopback-Adresse ein.',
    'Saisissez une adresse HTTPS ou une adresse HTTP avec une IPv4 privée ou une adresse de bouclage.',
    'Introduce una dirección HTTPS o una dirección HTTP con una IPv4 privada o de bucle invertido.',
  ],
  'Enter a token of 32 to 256 letters, digits, hyphens or underscores.': [
    'Gib einen Token mit 32 bis 256 Zeichen ein. Erlaubt sind Buchstaben, Ziffern, Bindestriche und Unterstriche.',
    'Saisissez un jeton de 32 à 256 caractères parmi les lettres, chiffres, traits d’union et tirets bas.',
    'Introduce un token de 32 a 256 letras, dígitos, guiones o guiones bajos.',
  ],
  'Connected to the slicing server.': [
    'Mit dem Slicing-Server verbunden.',
    'Connexion au serveur de découpe établie.',
    'Conexión con el servidor de laminado establecida.',
  ],
  'Could not connect to the slicing server. Check the URL and token.': [
    'Die Verbindung zum Slicing-Server ist fehlgeschlagen. Prüfe die URL und den Token.',
    'Impossible de se connecter au serveur de découpe. Vérifiez l’URL et le jeton.',
    'No se pudo conectar con el servidor de laminado. Comprueba la URL y el token.',
  ],
  'Slicing server settings saved.': [
    'Die Einstellungen für den Slicing-Server wurden gespeichert.',
    'Les paramètres du serveur de découpe ont été enregistrés.',
    'Se guardaron los ajustes del servidor de laminado.',
  ],
  'Slicing on this device is selected.': [
    'Slicing auf diesem Gerät ist ausgewählt.',
    'La découpe sur cet appareil est sélectionnée.',
    'Se seleccionó el laminado en este dispositivo.',
  ],
  'Slicing server settings removed.': [
    'Die Einstellungen für den Slicing-Server wurden entfernt.',
    'Les paramètres du serveur de découpe ont été supprimés.',
    'Se eliminaron los ajustes del servidor de laminado.',
  ],
  'Could not read the protected server settings.': [
    'Die geschützten Servereinstellungen konnten nicht gelesen werden.',
    'Impossible de lire les paramètres protégés du serveur.',
    'No se pudieron leer los ajustes protegidos del servidor.',
  ],
  'Could not save the protected server settings.': [
    'Die geschützten Servereinstellungen konnten nicht gespeichert werden.',
    'Impossible d’enregistrer les paramètres protégés du serveur.',
    'No se pudieron guardar los ajustes protegidos del servidor.',
  ],
  'Could not remove the protected server settings.': [
    'Die geschützten Servereinstellungen konnten nicht entfernt werden.',
    'Impossible de supprimer les paramètres protégés du serveur.',
    'No se pudieron eliminar los ajustes protegidos del servidor.',
  ],
  'Server source code (AGPL)': [
    'Server-Quellcode (AGPL)',
    'Code source du serveur (AGPL)',
    'Código fuente del servidor (AGPL)',
  ],
};
