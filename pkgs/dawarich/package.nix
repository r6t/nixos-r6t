{ dawarich }:

dawarich.overrideAttrs (oldAttrs: {
  patches = (oldAttrs.patches or [ ]) ++ [
    ./0001-immich-omit-unset-date-bounds.patch
    ./0002-immich-connection-test-thumbnail.patch
  ];
})
