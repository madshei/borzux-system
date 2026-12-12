# Borzux UTF-8 default for login shells and kwtty sessions.
# Keep a user-selected locale, including explicitly selected non-C locales.
case ${LC_ALL:-${LC_CTYPE:-${LANG:-C}}} in
  C|POSIX)
    unset LC_ALL LC_CTYPE
    export LANG=C.UTF-8
    ;;
esac
