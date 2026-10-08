import CumulusAssets

/// The import map. Rails analogue: `config/importmap.rb` (Cumulus ADR 0011).
let importmap: Importmap = [
    .pin("application"),  // app/javascript/application.js
    .pin("@hotwired/turbo", to: "turbo.min.js"),  // vendor/javascript/
    .pin("@hotwired/stimulus", to: "stimulus.min.js"),
    .pin("@hotwired/stimulus-loading", to: "stimulus-loading.js"),
    .pinAll(from: "app/javascript/controllers", under: "controllers"),
]
