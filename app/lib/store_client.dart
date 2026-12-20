/// The independent iPad build uses remote presets and customer-hosted slicing.
const bool storeClient = bool.fromEnvironment('MOBILE_SLICER_STORE_CLIENT');
const String editionLicenses = storeClient
    ? 'Mobile Slicer · MIT\nOrcaSlicer Server · AGPL-3.0'
    : 'Mobile Slicer Community · AGPL-3.0';
