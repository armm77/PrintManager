# Polkit Authentication Agent Notes

`pkexec` requires a Polkit authentication agent in the user's graphical session.
`polkitd` alone is not enough. If no agent is running, a graphical application
launched with `openapp` can fail with:

    Error creating textual authentication agent: Error opening current controlling terminal for the process (`/dev/tty`): No such device or address

For current controlled testing, use:

    make build-helper-sudo

when no graphical Polkit agent is running.

For future NEXTSPACE integration, implement or start a session authentication agent
before using:

    make build-helper-pkexec

Known agent process names checked by PrintManager include:

- polkit-gnome-authentication-agent-1
- polkit-kde-authentication-agent
- lxqt-policykit-agent
- mate-polkit
- xfce-polkit
- polkit-mate-authentication-agent

