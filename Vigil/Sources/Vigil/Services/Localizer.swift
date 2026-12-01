import Foundation
import SwiftUI

/// Runtime-switchable translations. SwiftUI's built-in lookup follows the
/// system language and needs a relaunch, so strings go through `L()` instead.
/// Missing keys fall back to English (the key itself).
final class Localizer: ObservableObject {
    static let shared = Localizer()

    enum Language: String, CaseIterable, Identifiable {
        case system, en, es, fr, de
        var id: String { rawValue }
        var title: String {
            switch self {
            case .system: return "System"
            case .en: return "English"
            case .es: return "Español"
            case .fr: return "Français"
            case .de: return "Deutsch"
            }
        }
    }

    @Published var language: Language {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "language") }
    }

    init() {
        language = Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .system
    }

    var resolved: String {
        if language != .system { return language.rawValue }
        let preferred = Locale.preferredLanguages.first?.prefix(2).lowercased() ?? "en"
        return ["es", "fr", "de"].contains(preferred) ? preferred : "en"
    }

    func string(_ key: String) -> String {
        Translations.table[resolved]?[key] ?? key
    }
}

func L(_ key: String) -> String { Localizer.shared.string(key) }

/// Translated text that redraws when the language changes.
struct LText: View {
    @ObservedObject private var loc = Localizer.shared
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View { Text(loc.string(key)) }
}

enum Translations {
    static let table: [String: [String: String]] = ["es": es, "fr": fr, "de": de]

    static let es: [String: String] = [
        "Summary": "Resumen", "Performance": "Rendimiento", "Processes": "Procesos", "Apps": "Apps",
        "Bluetooth": "Bluetooth", "Cleanup": "Limpieza", "Agents": "Agentes", "Monitor": "Supervisar", "Space": "Espacio", "Disk space": "Espacio en disco",
        "CPU": "CPU", "Memory": "Memoria", "Network": "Red", "Disk": "Disco", "Energy": "Energía",
        "GPU": "GPU", "Neural Engine": "Neural Engine", "Power": "Energía", "Thermals": "Temperaturas",
        "Battery": "Batería", "1 hour": "1 hora", "24 hours": "24 horas", "7 days": "7 días", "30 days": "30 días",
        "Top apps": "Apps principales", "Quit": "Salir", "Force Quit": "Forzar salida", "Pause": "Pausar",
        "Resume": "Reanudar", "Uninstall…": "Desinstalar…", "Move to Trash": "Mover a la papelera",
        "Cancel": "Cancelar", "Settings": "Ajustes", "General": "General", "Appearance": "Apariencia",
        "Language": "Idioma", "Monitoring profile": "Perfil de monitorización", "Launch at login": "Abrir al iniciar sesión",
        "Search": "Buscar", "Scan": "Analizar", "Clean": "Limpiar", "Installed": "Instaladas",
        "Startup items": "Elementos de arranque", "Info": "Información", "Storage": "Almacenamiento",
        "Clear caches": "Vaciar cachés", "Scan nearby": "Buscar cerca", "Connect": "Conectar",
        "Disconnect": "Desconectar", "Forget…": "Olvidar…", "Rename…": "Renombrar…", "License": "Licencia",
        "Updates": "Actualizaciones", "Check for updates": "Buscar actualizaciones", "Privacy": "Privacidad",
        "Permissions": "Permisos", "Privileged helper": "Asistente con privilegios", "Units": "Unidades",
        "Sidebar": "Barra lateral", "Optimize": "Optimizar", "Review": "Revisar", "History": "Historial",
        "Keep list": "Lista de exclusión", "Export CSV": "Exportar CSV", "Processes tree": "Árbol de procesos",
    ]

    static let fr: [String: String] = [
        "Summary": "Résumé", "Performance": "Performances", "Processes": "Processus", "Apps": "Apps",
        "Bluetooth": "Bluetooth", "Cleanup": "Nettoyage", "Agents": "Agents", "Monitor": "Surveiller", "Space": "Espace", "Disk space": "Espace disque",
        "CPU": "CPU", "Memory": "Mémoire", "Network": "Réseau", "Disk": "Disque", "Energy": "Énergie",
        "GPU": "GPU", "Neural Engine": "Neural Engine", "Power": "Alimentation", "Thermals": "Températures",
        "Battery": "Batterie", "1 hour": "1 heure", "24 hours": "24 heures", "7 days": "7 jours", "30 days": "30 jours",
        "Top apps": "Apps principales", "Quit": "Quitter", "Force Quit": "Forcer à quitter", "Pause": "Suspendre",
        "Resume": "Reprendre", "Uninstall…": "Désinstaller…", "Move to Trash": "Placer dans la corbeille",
        "Cancel": "Annuler", "Settings": "Réglages", "General": "Général", "Appearance": "Apparence",
        "Language": "Langue", "Monitoring profile": "Profil de surveillance", "Launch at login": "Ouvrir à la connexion",
        "Search": "Rechercher", "Scan": "Analyser", "Clean": "Nettoyer", "Installed": "Installées",
        "Startup items": "Éléments de démarrage", "Info": "Infos", "Storage": "Stockage",
        "Clear caches": "Vider les caches", "Scan nearby": "Rechercher à proximité", "Connect": "Connecter",
        "Disconnect": "Déconnecter", "Forget…": "Oublier…", "Rename…": "Renommer…", "License": "Licence",
        "Updates": "Mises à jour", "Check for updates": "Rechercher des mises à jour", "Privacy": "Confidentialité",
        "Permissions": "Autorisations", "Privileged helper": "Assistant privilégié", "Units": "Unités",
        "Sidebar": "Barre latérale", "Optimize": "Optimiser", "Review": "À vérifier", "History": "Historique",
        "Keep list": "Liste d’exclusion", "Export CSV": "Exporter en CSV", "Processes tree": "Arborescence",
    ]

    static let de: [String: String] = [
        "Summary": "Übersicht", "Performance": "Leistung", "Processes": "Prozesse", "Apps": "Apps",
        "Bluetooth": "Bluetooth", "Cleanup": "Aufräumen", "Agents": "Agenten", "Monitor": "Überwachen", "Space": "Speicher", "Disk space": "Speicherplatz",
        "CPU": "CPU", "Memory": "Speicher", "Network": "Netzwerk", "Disk": "Festplatte", "Energy": "Energie",
        "GPU": "GPU", "Neural Engine": "Neural Engine", "Power": "Leistungsaufnahme", "Thermals": "Temperaturen",
        "Battery": "Batterie", "1 hour": "1 Stunde", "24 hours": "24 Stunden", "7 days": "7 Tage", "30 days": "30 Tage",
        "Top apps": "Top-Apps", "Quit": "Beenden", "Force Quit": "Sofort beenden", "Pause": "Anhalten",
        "Resume": "Fortsetzen", "Uninstall…": "Deinstallieren…", "Move to Trash": "In den Papierkorb",
        "Cancel": "Abbrechen", "Settings": "Einstellungen", "General": "Allgemein", "Appearance": "Erscheinungsbild",
        "Language": "Sprache", "Monitoring profile": "Überwachungsprofil", "Launch at login": "Bei Anmeldung öffnen",
        "Search": "Suchen", "Scan": "Scannen", "Clean": "Aufräumen", "Installed": "Installiert",
        "Startup items": "Startobjekte", "Info": "Info", "Storage": "Speicher",
        "Clear caches": "Caches leeren", "Scan nearby": "In der Nähe suchen", "Connect": "Verbinden",
        "Disconnect": "Trennen", "Forget…": "Ignorieren…", "Rename…": "Umbenennen…", "License": "Lizenz",
        "Updates": "Updates", "Check for updates": "Nach Updates suchen", "Privacy": "Datenschutz",
        "Permissions": "Berechtigungen", "Privileged helper": "Privilegierter Helfer", "Units": "Einheiten",
        "Sidebar": "Seitenleiste", "Optimize": "Optimieren", "Review": "Prüfen", "History": "Verlauf",
        "Keep list": "Ausnahmeliste", "Export CSV": "Als CSV exportieren", "Processes tree": "Prozessbaum",
    ]
}
