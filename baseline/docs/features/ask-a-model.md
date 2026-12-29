# Ask a model about code
covers: turning on AI features, adding a provider or using Apple's model, asking about a line, a selection or a file in the chat, and managing conversations

## What it is and why

Ask a language model to explain the code you are reading, in a chat beside it. You choose who answers: Apple's model on the iPad, a company with an API such as OpenAI or Anthropic, or a server of your own such as Ollama. The model can look up other code of the project when it needs to.

## Who can use it

Anyone who turns it on. It is off at first. You also need one of these:

| Model | What it needs | Where your code goes |
| --- | --- | --- |
| Apple On-Device | iPadOS 26 and an iPad with Apple Intelligence turned on | It stays on the iPad |
| OpenAI, Anthropic, OpenRouter or another provider | An API key of your own. The provider bills you. | To that provider |
| Ollama or another server of yours | Its address in your network | To that server |

## What a person can do

```mermaid
flowchart TD
    Settings[Settings: turn on AI Features] --> Model{Which model?}
    Model -->|Apple On-Device| Ask
    Model -->|Provider or own server| Add[Add Provider, check the connection, choose models]
    Add --> Ask[Tap a line number, or Ask for a selection or file]
    Ask --> Chat[Chat opens beside the code]
    Chat --> Question[Type a question or pick a suggestion]
    Question --> First{Anything new to agree to?}
    First -->|Yes| Agree[Read what goes to whom, then Send]
    First -->|No| Answer
    Agree --> Answer[Read the answer]
    Answer -->|Follow-up| Question
    Answer -->|Ask about another place| Join[Add to This Chat, or New Chat]
    Join --> Question
```

1. Tap **Settings**, the gear in the toolbar, and turn on **AI Features**. Apple's model is listed with what it still needs, if anything.
2. To use another model, tap **Add Provider…**. Pick one or **Custom**, enter the API key, tap **Check Connection** and choose the models to show in the chat. The key is kept in the Keychain of this iPad and is not shown again.
3. Ask about code in one of these ways.

   | About | How |
   | --- | --- |
   | A line | Tap its number. With VoiceOver, use the action **Ask About a Line**. |
   | Some lines or a part of one | Select the text and choose **Ask** in its menu. |
   | A whole file, also Markdown or a preview | Tap **Ask** in the header above it. **Chat** in the toolbar does the same for the main pane when no chat was started. |

4. Type a question, or tap a suggestion such as **Explain this line**. Below the code you see how much of the file goes along. The menu under the title changes the model, also in the middle of a conversation.
5. Before your first question to a provider, **Send Code?** says who will receive the code. You are asked again when the provider's address changes. The same alert names every file that may hold passwords or keys and that this provider has not received in the conversation yet. If you go on with another provider, you are warned again. The alert also says when a part of the conversation that only Apple's model has seen would leave the iPad. **Cancel** sends nothing.
6. The answer appears as it is written. **Stop** ends it and keeps the text so far. Under it stand the files the model looked at, the model's name and the tokens used, if the provider says. A link in an answer shows its whole address before it opens.
7. Ask about another place while a chat is open, and choose **Add to This Chat** to ask how the two work together, or **New Chat**. What you added waits above the question field and can be removed until you send.
8. A dot beside a line number marks code with a conversation. Tap the number to open it. **Conversations** in the chat lists all of the open project. Swipe to delete one.
9. Close the chat with **Hide Chat**. It comes back as you left it, also after a Pull or a change of branch.

The chat is on the right of the code. When there is little room, the sidebar closes until the chat does, and in a narrow window the chat lies over the code.

In **Settings** you can also turn AI off for the open repository or folder, turn **Conversation History** off, and delete all conversations. Conversations stay on the iPad and are not in its backups. [Removing a repository](git-library.md) deletes its conversations.

## When things go wrong

| What you see | What to do |
| --- | --- |
| **No Model Yet** | Add a provider, or do what the text says Apple's model needs. |
| The server could not be reached | Check that it runs and that the iPad is connected. For a server on your computer, use the computer's address and not `localhost`, and let it accept connections from your network. |
| The provider did not accept the API key | Enter the key again in **Settings**. |
| The conversation is too long for the model | Start a new one, or choose a model with a larger context. |
| **Only a server on your local network can be used without HTTPS.** | Use an `https://` address. |
| **This code has changed. This is how it was.** | The conversation shows the old code. Start a new one about the code as it is now. |
| An answer failed or was stopped | Tap **Try Again**, or ask something else. |

## Limits today

- Answers can be wrong. A note says when the model got only a part of the file, could not look anything up, or had to leave out earlier messages.
- Apple's model has little room and cannot look up other code. It suits short questions about a few lines.
- A model cannot read files that usually hold passwords or keys, cannot run code and cannot change anything.
- With **Conversation History** off, a conversation ends when you start another one or leave the project.
- If your own server takes in less than **Context Size** says, it may drop the code without telling.

[Ask a model in the course](../course/15-ask-a-model-about-code.md)
