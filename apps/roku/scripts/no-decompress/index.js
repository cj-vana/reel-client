'use strict';

module.exports = function disabledDecompress() {
  return Promise.reject(new Error('Archive extraction is disabled in Reel Roku unit tests.'));
};
