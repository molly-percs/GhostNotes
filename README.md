# GhostNotes

Transparente, schwebende Notizen für Windows – komplett in PowerShell + WPF, ohne externe Abhängigkeiten und ohne Installation.

## Features

- **Unsichtbar bei Bildschirmfreigabe**: Notizen werden automatisch vor Screen-Capture / Bildschirmfreigaben (Teams, Zoom, OBS usw.) verborgen (`SetWindowDisplayAffinity`).
- **Freie Transparenz & Farben**: Hintergrund- und Textfarbe sowie Deckkraft lassen sich frei anpassen – oder schnell per **Rechtsklick halten + nach links/rechts ziehen** ändern.
- **Rich-Text-Formatierung**: Fett, Kursiv, Unterstrichen, Durchgestrichen, Ausrichtung, Aufzählungen, Nummerierungen, Schriftgröße sowie sauberes Einfügen aus Browsern, Office und Markdown-Apps (HTML, RTF und Markdown werden automatisch formatiert übernommen).
- **Immer im Vordergrund (Pin)**: Jede Notiz lässt sich einzeln nach vorne pinnen oder nach hinten legen.
- **Globales Tastenkürzel**: `Win + Alt + Plus` erstellt aus jeder Anwendung heraus eine neue Notiz.
- **Übersicht**: Alle Notizen nach Datum gruppiert verwalten, suchen/öffnen und einzeln oder gesammelt löschen.
- **Lokale Speicherung**: Alle Notizen werden lokal als JSON unter `%USERPROFILE%\GhostNotes\notes.json` gespeichert – keine Cloud, keine Netzwerkaufrufe.

## Starten

### Direkt ohne Konsolenfenster
Doppelklick auf `Start-GhostNotes.vbs`.

### Per PowerShell
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\GhostNotes.ps1
```

### Desktop-Verknüpfung erstellen
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\Install-Shortcut.ps1
```

## Tastenkürzel & Bedienung

| Aktion | Kürzel / Geste |
|---|---|
| Neue Notiz (global) | `Win + Alt + Plus` |
| Transparenz ändern | Rechte Maustaste halten + links/rechts ziehen |
| Kontextmenü (Farben, Formatierung, Übersicht) | Rechtsklick |
| Fett / Kursiv / Unterstrichen | `Strg + B` / `Strg + I` / `Strg + U` |
| Schriftgröße ändern | `Strg + Plus` / `Strg + Minus` oder `Strg + Mausrad` |

## Umgebungsvariablen (optional)

- `GHOSTNOTES_HOME`: Eigener Speicherordner für `notes.json` und `error.log` (Standard: `%USERPROFILE%\GhostNotes`).
- `GHOSTNOTES_SHOWINCAPTURE`: Wenn gesetzt, sind Notizen auch bei Bildschirmfreigaben sichtbar.

## Voraussetzungen

- Windows 10 oder Windows 11 (mit vorinstallierter Windows PowerShell 5.1 & .NET WPF)
