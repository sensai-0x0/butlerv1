---
title: "Butler Your work, one step ahead"
source: "../Butler  Your work, one step ahead.pdf"
---

# Butler: Your work, one step ahead 

A sentence should be enough to teach your tools what to do next. But the best version of Butler starts helping before you have to write one. It notices the work you repeat, gets the next step ready, and lets you decide what should happen. 

## What weʼre building 

Weʼre not building another place to do work. Weʼre making the tools you already use feel like they know how you work. Start with the idea of Grammarly for how you work, not just how you write: a quiet suggestion when it matters, a clear reason when you look, and a choice before anything happens. 

Start with developers. Youʼve just changed something in checkout. You know thereʼs a test for it. You also know thereʼs a checklist somewhere, and that once the checks pass someone needs an update. None of that is especially difficult. The trouble is that you have to remember what comes next, find it, and carry the context over yourself. Butler takes work off your mind, not decisions out of your hands. 

The big idea isnʼt “tell an AI to do something.” Itʼs notice a habit, teach it in your own words, and stop having to explain it every time. The first version should earn that ambition with one small moment that feels unmistakably useful. 

## Three generations, three magic moments 

## Generation 1: “Thatʼs where I was going.” 

You save <mark>totals.ts</mark> . A small <mark>Butler · 1</mark> appears in the editor. Nothing moves. You open it and see the exact checkout test you were about to look for, along with a short reason it matched. You press Enter and youʼre there. If you donʼt need it, you keep working. 

The value: Stay in the work. Butler saves you a detour at the moment it would have happened. Itʼs useful on day one, without setup, a conversation, or a profile. It does not run the test, edit your file, or grab a key you were already using. 

How we know itʼs magic: The developer wasnʼt trying to use Butler. They were trying to find the right test. They get there faster and say, unprompted, “Thatʼs where I was going.” If their normal editor shortcut is just as good, we havenʼt earned the space yet. 

## Generation 2: “Thatʼs how I work.” 

The same developer o�en goes from <mark>refunds.ts</mark> to the release checklist. Thereʼs no obvious naming convention connecting the two. With learning switched on, Butler notices the pattern and offers the checklist: “This was your next file in 3 of 4 recent observations.” The developer recognizes it. Then they tell Butler, “A�er I save the refunds file, suggest opening the release 

checklist.” Butler reads that back as a rule for this file in this workspace. They confirm it once. On the next matching save, the same quiet offer is there. 

The value: Turn a habit into something you can keep. A suggestion from history is a guess the user can ignore. A routine they approve is an instruction they can inspect, edit, or turn off. They can also teach Butler from scratch with learning off. Either way, the daily interaction stays the same: reveal, then decide. 

How we know itʼs magic: The developer recognizes something specific to their workflow, corrects or confirms it without learning a builder, and comes back to find it working as agreed. If a simple form is faster or clearer, use the form. Language earns its place by making a routine easier to teach, not by making the demo sound smarter. 

## Generation 3: “I didnʼt have to carry that between tools.” 

Now the checkout change is ready for review. The developer teaches Butler: “When I mark a checkout change ready, run the checkout checks and dra� the issue update. Donʼt post it.” On a future change, Butler offers the routine and shows the checks and the issue it will use. The developer approves the plan. Butler runs the authorized checks, gathers the results, and brings back a dra�. The report is plain: “Checkout checks passed. Issue update dra�ed. Nothing posted.” If a check fails, Butler says what failed and what it le� undone. It doesnʼt quietly turn a failed handoff into a success story. 

The value: Finish the handoff without being the messenger. The developer no longer has to move results between the editor, the test runner, and the issue tracker. They still see what will happen, what actually happened, and what needs their judgment. Permission to run one bounded routine is not permission to post, merge, or deploy. 

How we know itʼs magic: The developer can pick up the result without opening every tool to double-check what Butler did. They can say what was done, what was not done, and what to do next. When Butler gets something wrong or canʼt finish, they trust the account it gives them. 

## What makes the combination work 

- Use the context before asking for a prompt. Butler should have something useful to offer at the right moment. The developer shouldnʼt have to stop and explain where they are just to find an obvious next file. 

- Learn the pattern, not the person. Start with the smallest amount of opt-in, local evidence that can make a handoff better. “You o�en go here a�er this” is useful; “weʼve built a profile of everything you do” would undermine the product. What Butler observed, what the user taught it, and what the user authorized are separate. 

- Use language to teach, not to hide complexity. The sentence is the easy part. Read back the trigger, scope, and effect in plain language. If “the checklist” could mean two things, ask. If Butler canʼt do something, say so before saving the rule. 

- Make the next step concrete. Show the exact file, check, or destination, not “I can help with that.” The everyday handoff should take two steps, not a conversation: look at whatʼs 

offered, then choose. Setup and consequential actions can require extra review; donʼt hide those steps to protect a click count. 

- Ask for more trust only a�er delivering more value. Opening a local file is different from running a check. Running a check is different from posting to a shared issue. Donʼt carry permission from one to the next. Keep silence, cancel, disable, and clear failure feedback as real parts of the experience. 

## The 10.0/5.0 bar 

I wouldnʼt call it a 10.0/5.0 product because someone said “wow” in a demo. Iʼd call it that when they switch it off and feel the extra work come back. First, they miss the right file being ready. Then, they miss their own routines showing up without another prompt. Finally, they miss being able to finish a handoff without carrying every little piece themselves. The relief should grow across generations. The surprise shouldnʼt have to. 

What we build now: One quiet, keyboard-friendly handoff in VS Code. Make it useful before it learns. Prove that it gets better with a little history, then test whether one sentence is a better way to teach a routine. Cross-tool execution is the direction, not an MVP promise. If we canʼt make the first handoff something people miss, we havenʼt earned the third. 

The ambition goes beyond engineering. The same kind of handoff happens whenever someone finishes work in one tool and has to pick it up in another. We start in VS Code because the moment is specific enough to get right, not because itʼs where the idea ends. 

