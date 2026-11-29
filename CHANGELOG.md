# Changements

Les versions précédentes sont décrites sur la [page des versions](https://github.com/czj/archiviste/releases).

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
