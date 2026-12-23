#!/usr/bin/env bash
# docs/frontend/architecture.md § Layout: core imports no feature, and neither
# imports the files next to main.dart. Run from app/.
own="^(import|export) '(package:tikum/|(\.\./)+)"
! { grep -rnE "$own(router\.dart|main\.dart|dev/)" lib/core lib/features ||
  grep -rnE "${own}features/" lib/core; }
