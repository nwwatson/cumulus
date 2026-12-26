# Trial page

This page exists to prove the toolchain. It is not a guide, and it goes away
when the first real one lands.

## A model

The struct below is a region of a Swift file that the gate compiles:

@Sample(file: "Post.swift", region: "model")

## An action

`find` throws when nothing matches, and the reader gets a 404:

@Sample(file: "PostsController.swift", region: "show")

## A template

A template sample goes through the same build plugin an app uses:

@Sample(file: "views/posts/show.html")

Shell commands stay in the Markdown, because nothing compiles them:

```bash
cumulus new blog
```
