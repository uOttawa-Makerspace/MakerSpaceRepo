// The server search of a user picker, shared by the tom-select presets and the admin booking picker.
//
// Returns the `load` and `shouldLoad` settings of a Tom Select:
//  - nothing is asked below `minLength` characters;
//  - `request(query)` fetches the answer. A missing answer (null or undefined) or a failed request answers the
//    list with no options, so the picker never keeps waiting; `onError(error)` hears about a failure;
//  - an answer is offered, through `offer(answer, query, picker)` (which returns the options to show), only while its
//    query is still the current one. `current(picker)` tells the text now wanted and defaults to the text of
//    the last search asked for, so a slow answer to "ab" can never replace the answer to "abc".
// A search whose answer was dropped is forgotten by the picker, so typing the same text again asks again.
/**
 * @param {{
 *   minLength: number,
 *   request?: (query: string) => Promise<any>,
 *   offer?: (answer: any, query: string, picker: any) => any,
 *   onError?: (error: unknown) => void,
 *   current?: (picker: any) => string | null,
 * }} settings
 */
export function remoteUserSearch({
  minLength,
  request,
  offer,
  onError,
  current,
}) {
  let latest = null;
  const wanted = current ?? (() => latest);

  return {
    shouldLoad: (query) => query.length >= minLength,
    /** @this {import("tom-select").default} */
    load(query, callback) {
      latest = query;
      let calledBack = false;
      const dropped = () => {
        const searched = this.loadedSearches;
        if (searched) delete searched[query];
        if (!calledBack) callback();
      };
      const answered = (answer) => {
        if (answer == null || wanted(this) !== query) return dropped();
        const options = offer(answer, query, this);
        calledBack = true;
        callback(options);
      };
      if (wanted(this) !== query) return dropped();
      request(query)
        .then(answered)
        .catch((error) => {
          onError?.(error);
          dropped();
        });
    },
  };
}
