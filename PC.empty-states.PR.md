Empty pages explain what belongs there and how sharing fills them. Copy only; Podcasts uses the same words in Debug and Release.

| Page | Old words | New words |
| --- | --- | --- |
| Podcasts (Release) | your episodes will land here. / the first one comes after your first week. | your episodes bring together what you've shared. / they appear here as you write or talk about your days. |
| Podcasts (Debug) | your episodes appear here every sunday. | your episodes bring together what you've shared. / they appear here as you write or talk about your days. |
| Goals | Retro is still getting to know you. | What you want and what you're working towards will appear here. Retro looks for these in what you write or say. |
| You (nothing found after asking) | nothing in your bank speaks to this yet. | answers about you appear here, drawn from what you share. try writing or talking about what's on your mind. |
| Journal drawer | nothing yet. say anything. / what you say shows up here, by day | your words, gathered by day. / write or say anything in your journal to keep it here. |

Validation: all four page copy checks failed before the change and pass after it (`node --test Retrospect/RetrospectTests/Features/EmptyStateCopy.test.mjs`). Existing Swift word assertions are updated without weakening them; iOS verification runs in wrapper prepush.

Merge gate: the founder must read the words above before merge.
