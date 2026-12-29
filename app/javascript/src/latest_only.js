// For a page that may ask again before the last answer is in. Each request
// handed over supersedes the ones before it: neither the answer nor the failure
// of an older one is ever heard.
export function latestOnly() {
  let latest = 0;
  /**
   * @template T
   * @param {Promise<T>} request
   * @returns {Promise<T>}
   */
  return (request) => {
    const turn = ++latest;
    return new Promise((resolve, reject) => {
      request.then(
        (answer) => turn === latest && resolve(answer),
        (error) => turn === latest && reject(error),
      );
    });
  };
}
