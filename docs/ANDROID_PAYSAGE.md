# Android build « paysage »

Each push to this branch builds the phone APK and publishes it to the
`android-paysage` pre-release as « BitChord <version>-p<N> », where N is the
workflow's run number. The installed app offers the update when N is greater
than its own build number. A commit whose message contains
`[sans publication]` only checks the signing key and publishes nothing.

To test the update popup, push any small change: the next run number
becomes the new build offered to the phone.
