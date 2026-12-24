# ADR-096: SearXNG answers come from Workers AI, with the local model as fallback

**Date:** 2026-12-24
**Status:** Accepted.

## Context

The answer box in SearXNG was written by a 4.6B model on the Ollama LXC. The CPU reads about
170 tokens a second, so the model could only see about 1,000 characters of source text, took
4 to 5 seconds to start, and mixed up numbers (it named a wrong tax threshold in
tests).

## Options

- **Bigger local model.** The host has a Ryzen 7 5825U with DDR4 memory. Generation speed is
  bound by memory bandwidth, which CPU and iGPU share, so a larger model is slower on either.
- **iGPU.** Ollama with Vulkan lost the device under parallel requests (451 crashes in a day),
  and ROCm does not support this chip.
- **Groq free tier.** The owner could not create an account.
- **Workers AI.** The Cloudflare account exists already, 10,000 neurons a day are free, and
  Cloudflare states that it neither trains on nor retains normal inference requests.

## Decision

A small Worker runs `gpt-oss-120b` and streams the answer. The local model answers when the
Worker is missing, fails, or has reached its daily limit.

## Cost protection

1. The account is on the Workers Free plan, which returns an error past the free amount.
2. The Worker books the worst case of each request before calling the model and stops at
   9,000 neurons a day, so the usage stays free even if the plan is upgraded one day.
3. Only requests with the bearer token reach the model.

## Trade-offs

The search query and passages of the result pages leave the homelab for Cloudflare. Paperless
documents do not: paperless-gpt keeps using the local model.

## Rollback

Delete the Secret `searxng-ai-worker` and restart SearXNG. Answers are local again.
