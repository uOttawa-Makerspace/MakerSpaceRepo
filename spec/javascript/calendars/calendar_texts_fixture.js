// The words a page gives its calendar element (CalendarHelper#calendar_texts_data
// over config/locales/calendars.yml), in English and in French.
export const CALENDAR_TEXTS = {
  en: {
    hints: {
      closeHint: "Close",
      timeHint: "Time",
      eventHint: "Event",
      navLinkHint: "Go to $0",
    },
    daysButtonHints: { prev: "Previous days", next: "Next days" },
    showMyShiftsOnly: "Show My Shifts Only",
    showAllShifts: "Show All Shifts",
    enableOverlap: "Enable Event Overlap",
    disableOverlap: "Disable Event Overlap",
    showWeekends: "Show Weekends",
    hideWeekends: "Hide Weekends",
    publishDrafts: {
      timeGridWeek: "Publish This Week's Drafts",
      dayGridMonth: "Publish This Month's Drafts",
      timeGridDay: "Publish This Day's Drafts",
      listWeek: "Publish This Week's Drafts",
      staffWeek: "Publish This Week's Drafts",
      staffDay: "Publish This Day's Drafts",
    },
    deleteDrafts: {
      timeGridWeek: "Delete This Week's Drafts",
      dayGridMonth: "Delete This Month's Drafts",
      timeGridDay: "Delete This Day's Drafts",
      listWeek: "Delete This Week's Drafts",
      staffWeek: "Delete This Week's Drafts",
      staffDay: "Delete This Day's Drafts",
    },
    draftQuestion: {
      publish: {
        ask: {
          one: "Publish %{count} draft?",
          other: "Publish %{count} drafts?",
        },
        none: "No drafts start in the dates shown. To publish a repeating draft, go to the date it starts on.",
      },
      delete: {
        ask: {
          one: "Delete %{count} draft?",
          other: "Delete %{count} drafts?",
        },
        none: "No drafts to delete start in the dates shown. Repeating drafts cannot be deleted here.",
      },
      hidden: {
        one: "%{count} draft is not on screen and is included.",
        other: "%{count} drafts are not on screen and are included.",
      },
      counting: "Counting drafts…",
      failed: "The drafts could not be counted. Close this menu and try again.",
    },
    loadFailed: {
      events: "Events could not be loaded. Try reloading the page.",
      unavailabilities:
        "Unavailabilities could not be loaded. Try reloading the page.",
      imported:
        "Imported calendars could not be loaded. Try reloading the page.",
      shifts: "Your work schedule could not be loaded. Try reloading the page.",
      calendar: "Your calendar could not be loaded. Try reloading the page.",
      elsewhere:
        "Events in other spaces could not be loaded. Try reloading the page.",
    },
    away: {
      people: { one: "%{count} person away", other: "%{count} people away" },
      count: { one: "%{count} away", other: "%{count} away" },
      name: "%{people} on %{day}, %{start} to %{end}",
      allDayName: "%{count} on %{day}, all day",
      heading: "Away, %{start} to %{end}",
      headingAllDay: "Away all day",
      allDay: "All day",
      notCounted: {
        one: "Not counted: %{names}, who has a linked calendar that cannot be read.",
        other:
          "Not counted: %{names}, who have linked calendars that cannot be read.",
      },
    },
    nobodyAssigned: "Unassigned",
    staffView: {
      button: "Staff",
      column: "Staff member",
      nobody: "Nobody assigned",
      unlisted: "Not on the staff list",
      freeWeek: "free all week",
      freeDay: "free all day",
      freeWeekdays: "free Monday to Friday",
      away: "Away",
      awayThen: "away then",
      draft: "draft",
      assigned: "Assigned",
      emptyFree: "Empty means free",
      emptyHidden: "Empty: nothing shown",
      loading: "Loading…",
      incomplete: "Some entries could not be loaded",
      clashKey: "Away or in another space then",
      emptyWeekend: "Saturday and Sunday are empty and not shown.",
      elsewhere: "In another space",
      elsewhereThen: "in another space then",
      absencesHidden: "absences hidden",
      eventsHidden: "events hidden",
      unreadableRepeat:
        "A repeating entry cannot be read, so some may be missing.",
    },
    hours: "{hours} hrs",
    book: "Book",
    awayEntry: "Away",
  },
  fr: {
    hints: {
      closeHint: "Fermer",
      timeHint: "Heure",
      eventHint: "Événement",
      navLinkHint: "Aller au $0",
    },
    daysButtonHints: { prev: "Jours précédents", next: "Jours suivants" },
    showMyShiftsOnly: "Afficher seulement mes quarts",
    showAllShifts: "Afficher tous les quarts",
    enableOverlap: "Activer le chevauchement des événements",
    disableOverlap: "Désactiver le chevauchement des événements",
    showWeekends: "Afficher les fins de semaine",
    hideWeekends: "Masquer les fins de semaine",
    publishDrafts: {
      timeGridWeek: "Publier les brouillons de cette semaine",
      dayGridMonth: "Publier les brouillons de ce mois-ci",
      timeGridDay: "Publier les brouillons de cette journée",
      listWeek: "Publier les brouillons de cette semaine",
      staffWeek: "Publier les brouillons de cette semaine",
      staffDay: "Publier les brouillons de cette journée",
    },
    deleteDrafts: {
      timeGridWeek: "Supprimer les brouillons de cette semaine",
      dayGridMonth: "Supprimer les brouillons de ce mois-ci",
      timeGridDay: "Supprimer les brouillons de cette journée",
      listWeek: "Supprimer les brouillons de cette semaine",
      staffWeek: "Supprimer les brouillons de cette semaine",
      staffDay: "Supprimer les brouillons de cette journée",
    },
    draftQuestion: {
      publish: {
        ask: {
          one: "Publier %{count} brouillon?",
          other: "Publier %{count} brouillons?",
        },
        none: "Aucun brouillon ne commence aux dates affichées. Pour publier un brouillon récurrent, allez à la date où il commence.",
      },
      delete: {
        ask: {
          one: "Supprimer %{count} brouillon?",
          other: "Supprimer %{count} brouillons?",
        },
        none: "Aucun brouillon à supprimer ne commence aux dates affichées. Les brouillons récurrents ne peuvent pas être supprimés ici.",
      },
      hidden: {
        one: "%{count} brouillon n'est pas à l'écran et sera inclus.",
        other: "%{count} brouillons ne sont pas à l'écran et seront inclus.",
      },
      counting: "Décompte des brouillons…",
      failed:
        "Impossible de compter les brouillons. Fermez ce menu et réessayez.",
    },
    loadFailed: {
      events:
        "Les événements n'ont pas pu être chargés. Essayez de recharger la page.",
      unavailabilities:
        "Les indisponibilités n'ont pas pu être chargées. Essayez de recharger la page.",
      imported:
        "Les calendriers importés n'ont pas pu être chargés. Essayez de recharger la page.",
      shifts:
        "Votre horaire de travail n'a pas pu être chargé. Essayez de recharger la page.",
      calendar:
        "Votre calendrier n'a pas pu être chargé. Essayez de recharger la page.",
      elsewhere:
        "Les quarts dans d'autres espaces n'ont pas pu être chargés. Essayez de recharger la page.",
    },
    away: {
      people: {
        one: "%{count} personne absente",
        other: "%{count} personnes absentes",
      },
      count: { one: "%{count} absence", other: "%{count} absences" },
      name: "%{people} %{day}, de %{start} à %{end}",
      allDayName: "%{count} %{day}, toute la journée",
      heading: "Absences, de %{start} à %{end}",
      headingAllDay: "Absences toute la journée",
      allDay: "Toute la journée",
      notCounted: {
        one: "Hors décompte : %{names}, dont un calendrier lié ne peut pas être lu.",
        other:
          "Hors décompte : %{names}, dont des calendriers liés ne peuvent pas être lus.",
      },
    },
    nobodyAssigned: "Non assigné",
    staffView: {
      button: "Personnel",
      column: "Membre du personnel",
      nobody: "Personne d'assigné",
      unlisted: "Hors de la liste du personnel",
      freeWeek: "libre toute la semaine",
      freeDay: "libre toute la journée",
      freeWeekdays: "libre du lundi au vendredi",
      away: "Absence",
      awayThen: "absence à ce moment",
      draft: "brouillon",
      assigned: "Assigné",
      emptyFree: "Vide veut dire libre",
      emptyHidden: "Vide : rien d'affiché",
      loading: "Chargement…",
      incomplete: "Certaines entrées n'ont pas pu être chargées",
      clashKey: "Absence ou autre espace à ce moment",
      emptyWeekend: "Samedi et dimanche sont vides et ne sont pas affichés.",
      elsewhere: "Dans un autre espace",
      elsewhereThen: "dans un autre espace à ce moment",
      absencesHidden: "absences masquées",
      eventsHidden: "événements masqués",
      unreadableRepeat:
        "Une entrée répétée est illisible : il peut en manquer.",
    },
    hours: "{hours} h",
    book: "Réserver",
    awayEntry: "Absence",
  },
};

// The data attribute as the server writes it, for a page fixture.
export function textsAttribute(lang = "en") {
  const json = JSON.stringify(CALENDAR_TEXTS[lang]);
  return `data-calendar-texts="${json.replace(/&/g, "&amp;").replace(/"/g, "&quot;")}"`;
}
