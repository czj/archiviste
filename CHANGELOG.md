# Changements

Les versions précédentes sont décrites sur la [page des versions](https://github.com/czj/archiviste/releases).

## 1.5.0 — 2 décembre 2026

### Nouveau

- **Rechercher les mises à jour…** dans le menu Archiviste (sous « À propos ») et dans celui
  de l'icône : la recherche se fait tout de suite et répond toujours, par la proposition
  d'installer, « Archiviste est à jour » ou « Recherche impossible ». Une version déjà trouvée
  s'y annonce directement (« Installer Archiviste 1.5.0… »).
- **Une notification annonce chaque nouvelle version**, une seule fois : « Archiviste 1.5.0
  est disponible », avec un bouton Installer. La recherche automatique (au lancement, puis
  toutes les 12 heures) passait jusqu'ici inaperçue tant qu'on n'ouvrait ni un menu ni les
  Réglages.

### Corrections

- **Menus** : « Réglages… » n'apparaît plus deux fois dans le menu Archiviste, et l'entrée
  « Activer/Désactiver la règle » du menu Règles perd son « (Espace) », qui reste indiqué sur
  l'interrupteur de chaque règle.

## 1.4.1 — 1er décembre 2026

### Sécurité

- **Images : seuls les vrais formats attendus sont ouverts** (JPEG, PNG, HEIC/HEIF, WebP,
  TIFF), quelle que soit l'extension du fichier. Un fichier piégé déposé dans un dossier
  surveillé ne peut plus viser un décodeur d'image plus rare ; il est laissé tel quel
  (« Impossible d'ouvrir »).

## 1.4.0 — 1er décembre 2026

### Nouveau

- **Mises à jour automatiques** : Archiviste regarde au lancement, puis toutes les 12 heures,
  si une nouvelle version est publiée, et propose de l'installer (menu de l'icône, Réglages ›
  Général). L'app téléchargée n'est installée que si elle est signée avec la clé de publication
  d'Archiviste ; elle se rouvre ensuite toute seule. Désactivable.
- **Signature stable** : les versions sont signées avec un certificat Archiviste, plus en ad
  hoc. macOS garde donc les autorisations (piloter Mail…) d'une version à l'autre. Cette
  version-ci s'installe encore à la main, avec la commande d'installation ; les suivantes
  arriveront seules.

## 1.3.0 — 1er décembre 2026

### Nouveau

- **Factures reçues par mail** (Réglages › Mail) : les mails de vos libellés Gmail, lus dans
  Apple Mail, voient leurs PDF enregistrés dans le dossier de votre choix, où ils sont nommés
  et rangés comme les autres fichiers. Le mail reçoit ensuite le libellé `Archiviste/Traité`.
  Un mail sans PDF reçoit `Archiviste/À récupérer` (la facture est sur le site), ou est
  enregistré lui-même en PDF si vous le préférez.

## 1.2.1 — 30 novembre 2026

### Corrections

- **Annuler dans la page Règles** : ⌘Z annulait aussi, sans le dire, les modifications faites
  dans l'éditeur depuis, et pouvait faire disparaître une règle créée depuis une carte.
  Chaque modification compte maintenant comme une étape (« Annuler Modifier la règle »), et
  les champs affichent ce que l'annulation remet.
- **Modifier une règle juste avant de la supprimer ou de la déplacer** n'écrit plus dans la
  règle voisine.
- **Testeur de règles** : le lien vers la règle trouvée et « Créer une variante » visent la
  bonne règle, même après avoir réordonné la liste.
- **Renommer seulement la casse** (`facture.PDF` → `Facture.pdf`) ne donne plus
  `Facture - 1.pdf` et ne fait plus de copie de sauvegarde inutile.
- **Règle créée depuis un fichier daté** (`2026-09-16 - Facture EDF.pdf`, `(1) Facture.pdf`) :
  elle reprend maintenant ce fichier.
- **Règles en mots** : « Facture EDF » trouve aussi `Facture.EDF.pdf`, et une expression
  `Facture[ _.-]+EDF` modifiée en mots garde le point.
- **Disque éjecté ou partage perdu pendant que l'app tourne** : les fichiers arrivés
  entre-temps sont repris à son retour. Avant, ils passaient pour déjà présents.
- **Dossier relais vers un disque absent** : les fichiers attendent le disque au lieu
  d'échouer une fois pour toutes (ou de partir dans un dossier créé sur le Mac).
- **Configuration illisible au démarrage** : les fichiers arrivés pendant que l'app était
  fermée sont repris une fois le fichier corrigé.
- **« Ranger maintenant »** ne retient plus les fichiers qu'un dossier relais vient de
  transmettre : ils sont rangés comme à leur arrivée.
- **« Annuler » d'une notification** marche encore après avoir corrigé le nom dans la fenêtre.
- **Calendrier du Mac autre que grégorien** (bouddhiste, japonais, hébraïque) : les dates des
  noms restent grégoriennes, et l'app ne plante plus certains jours.
- **Dates abrégées** : « 12 avr. 2026 », « 3 fév. 2026 » et « 15 aoû. 2026 » sont reconnues.
- **Photos d'un appareil jamais mis à l'heure** : plus de nom en `0000-00-00`.
- **OCR sur un Mac virtuel** (ou sans accès au moteur neuronal) : quand la reconnaissance
  précise de Vision ne peut pas se charger, Archiviste passe à la rapide au lieu de ne rien lire.
- **Ménage du dossier des originaux** (option « Mettre à la corbeille… ») : un document
  Pages, Numbers ou Keynote part en entier, jamais en morceaux. Un dossier caché (`.git`) est
  laissé tel quel, et un dossier vidé va à la corbeille au lieu d'être supprimé.
- **Réglages** : « Mes noms » affiche les noms remis par « Revenir à config.json » (avant, la
  frappe suivante rétablissait les anciens). Un délai écrit à la main dans `config.json`
  s'affiche au lieu d'un menu vide.
- **Commande** : `archiviste a.pdf b.pdf` sans `--rename` propose des noms sans renommer,
  et une erreur pendant `--rename` donne un code de sortie 2.

## 1.2.0 — 29 novembre 2026

### Nouveautés

- **Règles selon la provenance** : une règle peut prendre les fichiers téléchargés depuis un
  site, d'après la « Provenance » des Informations du Finder. Par exemple, `impots.gouv.fr`
  range tout ce qui vient du site des impôts, quel que soit son nom, sans lire le document
  (clé `from` dans `rules.json`). Cela marche aussi pour les PDF qu'un espace client (banque,
  assurance) fabrique dans la page, dont Safari ne garde qu'une adresse `blob:`.
- **Plus de documents lus par les règles sur le contenu** : Word (`.docx`, `.doc`), RTF,
  OpenDocument, PowerPoint (`.pptx`), Pages, Numbers et Keynote, et les fichiers texte
  (`.txt`, `.md`, `.csv`, `.json`…), en plus des PDF, des images et d'Excel. Pour Pages,
  Numbers et Keynote, seule la première page est lue (par OCR, d'après l'aperçu que le
  document garde).
- **Le testeur de règles dit comment il a lu le contenu** (texte du PDF, OCR, tableur…), ou
  pourquoi il n'a pas pu. `archiviste --rules` aussi, avec la provenance du fichier.
- **Classeurs par trimestre** : sous-dossiers `2026-T1` à `2026-T4`, pratique pour une TVA
  trimestrielle.
- **Étiquettes du Finder** : une règle peut en poser sur ce qu'elle range (clé `tags`). En
  option (Réglages › Général), les fichiers que le modèle nomme reçoivent une étiquette de
  leur type (« Facture », « Relevé de compte »…).

### Plus fiable

- **Annuler ne touche que le bon fichier** : si le fichier renommé a été déplacé, supprimé
  ou remplacé par un autre du même nom, rien ne bouge et l'app le dit, de même si le dossier
  d'origine est sur un disque débranché. Le fichier est reconnu même après avoir rebranché
  son disque ou redémarré le Mac, et même sur une clé USB (FAT), qui réutilise les numéros de
  fichier. Les étiquettes posées par Archiviste sont retirées. Si l'annulation n'est pas
  possible, la carte garde ses boutons pour réessayer plus tard.
- **Annuler un fichier n'efface plus l'historique des autres** arrivés sous le même nom
  (« Scan.pdf », « document.pdf ») : ils restent annulables depuis l'historique et leurs
  notifications.
- **Un fichier n'est pris qu'une fois fini d'écrire** : en plus de la taille, Archiviste
  surveille la date de modification. Il attend aussi la fin des copies du Finder et
  d'AirDrop (y compris depuis un NAS), et ignore le fichier vide que Firefox réserve pendant
  un téléchargement. Une copie interrompue, restée 10 minutes sans bouger, est laissée de
  côté avec une carte qui le dit.
- **Le bon fichier est lu** : un fichier dont le nom contient des crochets
  (« Facture [2026].xlsx ») n'est plus confondu avec un voisin au nom proche.
- **Documents en paquet** (`.rtfd`, Pages enregistré en paquet) : déposés, ils ne sont plus
  ouverts comme des dossiers, ce qui renommait les fichiers qu'ils contiennent.
- **Fichiers système jamais touchés** : `.DS_Store`, `Thumbs.db`, `desktop.ini`, fichiers
  `._…`, verrous d'Office (`~$…`) et fichiers iCloud pas encore téléchargés.
- **Disque ou partage réseau débranché** : une règle qui range sous `/Volumes/…` ne crée
  plus rien sur le Mac. Le fichier attend, une notification le dit une fois, et il part dès
  que le disque revient. Un dossier surveillé sur un disque ou un partage branché après le
  lancement de l'app est surveillé dès qu'il arrive, et ce qui y est arrivé entre-temps est
  rattrapé.

Plusieurs de ces idées viennent de [Forel](https://github.com/lab421/forel). Elles ont été
réécrites pour Archiviste, sans reprendre son code.
