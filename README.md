# Workbench

Workbench is a macOS app for running coding agents. Each project is a folder, and each piece of work in a project is a tab with its own terminal. A tab can run in a new git worktree, in the project's main checkout, or in a plain folder.

A new tab opens on the new-work tab: a prompt field and a row of launch buttons. Each launch button starts an agent or a terminal with the prompt.

A Command-click on a Markdown file's path in a terminal, or a click on one in Claude Code's reply, opens the file, rendered and read-only, in a tab of its own. Finder's Open With menu does the same.

## Launch buttons

Workbench starts with two launch buttons: Claude and Terminal.

- Return in the prompt field starts the first launch button. The first launch button shows the Return key.
- Drag a launch button to change the order. The order applies to every project.
- To remove a launch button, right-click it and choose Remove. Terminal cannot be removed.
- To restore a removed Claude button, add the command `claude`.

## Custom agents

The Add button after the launch buttons adds a launch button for any command, such as another coding agent.

Workbench does not install agents. Install the agent first, so that the login shell finds its command.

1. Click Add.
2. Enter the command that starts the agent, with `"$WORKBENCH_PROMPT"` where the agent takes its prompt.
3. Click Add.

Before it adds the launch button, Workbench asks the login shell whether it finds the command. The check uses the first word of the command, after any `NAME=value` words. When the shell does not find the command, the Add modal shows an error and adds nothing.

Workbench shows the logo and the name of these agents: Amp, Codex, Copilot, Cursor, Gemini, Goose, Kiro, OpenCode, Pi and Qwen Code. Any other command shows a terminal symbol and its command name.

## Passing the prompt with `WORKBENCH_PROMPT`

Workbench puts the new-work prompt in the environment variable `WORKBENCH_PROMPT`. A custom command reads the prompt from that variable. Write the variable in double quotes, at the place where the agent takes its prompt:

```sh
opencode --prompt "$WORKBENCH_PROMPT"
pi "$WORKBENCH_PROMPT"
your-agent "$WORKBENCH_PROMPT"
```

The double quotes keep the prompt as one argument, with its spaces, quotes and new lines. Workbench never types the prompt into the shell, so a prompt of any length reaches the agent whole.

Workbench copies the prompt into a shell variable that is not exported, and removes `WORKBENCH_PROMPT` from the environment before the command runs. The agent receives the prompt as an argument, and the agent's environment and every program it starts have no `WORKBENCH_PROMPT`. A command with more than one part, such as `cd app && pi "$WORKBENCH_PROMPT"`, works the same way. In fish, Workbench uses a variable local to a `begin` block for the same result.

When the prompt is empty, the agent receives an empty argument, such as `pi ""`. Some agents reject an empty value for a flag. In zsh and bash, this form leaves out both the flag and the prompt when the prompt is empty:

```sh
opencode ${WORKBENCH_PROMPT:+--prompt} ${WORKBENCH_PROMPT:+"$WORKBENCH_PROMPT"}
```

Keep the two parts separate. zsh passes `${WORKBENCH_PROMPT:+--prompt "$WORKBENCH_PROMPT"}` to the agent as one argument.

fish has no equivalent form.

A command without `$WORKBENCH_PROMPT` starts with no prompt.

## Credits

The agent logos are from [Lobe Icons](https://github.com/lobehub/lobe-icons), under the MIT License. The app includes the licence as `LobeIconsLicense.txt`.
