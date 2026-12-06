# Glossary

The words Relic's code and docs use for its domain. Code names in parentheses.

- **Console** (`Platform`): a machine as players name it ("Game Boy Advance"), mapped to the Minerva folders that hold its games (No-Intro, Redump, FinalBurn Neo, MAME, TOSEC translations).
- **Catalogue**: every game of a console, grouped and ranked (`GameCatalog.games`). Built from the local index of Minerva's listings (`CatalogStore`).
- **Game** (`Game`): what a player sees as one entry: every edition of the same title, best one first.
- **Edition** (`Release`): one version of a game: a file, or one file per disc. Official (region, languages) or a fan translation (`translator`).
- **Best edition** (`Game.best`): the user's language first, then the closest region, then the latest revision.
- **Game search** (`GameSearch`): finds games by title across consoles, typos and French/English titles included. Owns its index; the app only updates it with a console's games and asks it.
- **Must-plays** (`GameCatalog.essentials`): a hand-made list of about 30 games per console.
- **Device** (`DevicesModel.Device`): one of the user's consoles: an SD card, a network console (SFTP) or a Windows shared folder. Its **profile** (`DeviceProfile`) says where games go and in which form.
- **Mirror** (`ArchiveFile`): the same file on Internet Archive, used when Minerva's torrent gets nothing.
