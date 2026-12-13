// Copy to config.js for local testing. In CI, config.js is generated from Terraform outputs.
// These values are public identifiers, not secrets.
window.APP_CONFIG = {
  apiUrl: "https://xxxxxxxxxx.execute-api.eu-north-1.amazonaws.com",
  clientId: "00000000-0000-0000-0000-000000000000",
  tenantId: "00000000-0000-0000-0000-000000000000",
  gaMeasurementId: "G-XXXXXXXXXX",
};
