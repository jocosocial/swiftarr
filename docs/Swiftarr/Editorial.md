# Editorial Guidance

Intended for Splashdot and other content publishing teams.

## User

Create the user with username `Splashdot`. This will then display as `@Splashdot` in most UIs. We discourage setting a Display Name of `Splashdot` as well since then most UIs will show `Splashdot @Splashdot`.

Consider uploading a profile picture to avoid falling back on the default randomized blocks.

## Content

### Forum Category

By default the `Splashdot` forum category now sorts by thread *Creation Time* rather than *Most Recent Post*. Creating threads by day in the staging area should allow you some better control over their ordering.

### Pinned Threads / Posts

Select threads can be pinned to the category to get sort priority.

Select posts within threads can be pinned to the top of the thread. Mobile apps show these on a different screen.

### Markdown

If you want to enable Markdown formatting the body must start with `<Markdown>`.

You can preview the markdown content of a post by pressing the *Preview* button in the post composer. Content is not saved until it is posted.

### Links

You can do relative links as long as they start with a `/`. Example:

```markdown
<Markdown>
Important Reminders for Loreto [here](/forum/29EFFAB5-A865-4120-B334-AEF458DD6636?start=0).
```

## Announcements

Deleting and creating a new announcement generates a push notification to all mobile users. Editing an existing announcement does not. If you need to make a correction it is a more better experience to edit existing announcement than to create a new one.

Announcements can contain markdown (by using the standard prefix from above), but the push notification content will strip the header and any markdown formatting. Use for limited text-oriented messaging. See the Links example above.

## Sample

````markdown
<Markdown>
<!-- Headings -->
# Heading 1
## Heading 2
### Heading 3

<!-- Text Style -->
**Bold**, *italic*, ***bold italic***, ~~strikethrough~~, `inline code`

> Blockquote with **formatting** inside

<!-- Links -->
[relative link](/forums), [external link](https://jococruise.com), autolink <https://twitarr.com>

<!-- Mentions & Custom -->
mention @admin, hashtag #hashtag and custom emoji :joco: :pirate:

<!-- Lists -->
- Bullet item
  - Nested bullet
1. Ordered item
2. Second item
- [x] Task done
- [ ] Task open

<!-- Tables -->
| Left | Center | Right |
|:-----|:------:|------:|
| a | b | c |

<!-- Code -->
```swift
let ship = "Nieuw Amsterdam"
```

<!-- Divider -->
---

<!-- Inline Images -->
![Image alt text](/img/emoji/small/ship.png) Inline image
````