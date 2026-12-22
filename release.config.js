const beforeVersionOne = { breaking: true, release: 'minor' };

const notesTheAppCanRead = [
  'gh api "repos/$GITHUB_REPOSITORY/releases/generate-notes" --jq .body',
  '-f tag_name=${nextRelease.gitTag}',
  '-f target_commitish=${nextRelease.gitHead}',
  '-f previous_tag_name=${lastRelease.gitTag}',
].join(' ');

module.exports = {
  branches: ['main'],
  plugins: [
    ['@semantic-release/commit-analyzer', { preset: 'conventionalcommits', releaseRules: [beforeVersionOne] }],
    [
      '@semantic-release/exec',
      {
        verifyReleaseCmd: 'echo "version=${nextRelease.version}" >> "$GITHUB_OUTPUT"',
        generateNotesCmd: notesTheAppCanRead,
        prepareCmd: 'bin/build-release ${nextRelease.version}',
      },
    ],
    [
      '@semantic-release/github',
      { assets: ['Fragments.zip'], successCommentCondition: false, failCommentCondition: false, releasedLabels: false },
    ],
  ],
};
