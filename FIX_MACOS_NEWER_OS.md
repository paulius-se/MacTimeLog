# MacTimeLog fix for newer macOS

Fixed old py2app / Python 2.7 bundle by:

1. Removing quarantine / extended attributes.
2. Extracting `Contents/Resources/lib/python2.7/site-packages.zip`
   directly into `Contents/Resources/lib/python2.7`.
3. Renaming `site-packages.zip` to `site-packages.zip.disabled`.
4. Re-signing all Mach-O files inside the app bundle with ad-hoc signature.
5. Re-signing the whole `.app`.

Useful command:

APP="/path/to/MacTimeLog/dist/MacTimeLog.app"

xattr -cr "$APP"

find "$APP/Contents" -type f -print0 | while IFS= read -r -d '' f; do
  if file "$f" | grep -q "Mach-O"; then
    codesign --remove-signature "$f" 2>/dev/null || true
    codesign --force --sign - "$f" || exit 1
  fi
done

codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict --verbose=4 "$APP"
