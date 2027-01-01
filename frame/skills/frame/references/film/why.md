# What the research found

2026-12-30. Five research jobs, about 150 searches and page reads. Most pages were read through a tool that summarises, so check a number at its source before publishing it.

## Measured
| Finding | Limits | Source |
|---|---|---|
| Longer prompts make less accurate pictures | 12 models, not Grok | [DetailMaster](https://arxiv.org/abs/2505.16915) |
| One, two, three edits at once: 85, 80, 75 out of 100 | Not Grok | [VIBE](https://arxiv.org/abs/2602.01851) |
| Exact shapes and positions are done badly, and edits leak | Not Grok | [PaintBench](https://arxiv.org/abs/2606.00188) |
| Video models: order of actions 15 to 29%, complex plot under 12% | Four older models, not Grok | [VBench-2.0](https://arxiv.org/html/2503.21755) |
| Looking real says little about correct physics | Older models | [Physics-IQ](https://arxiv.org/html/2501.09038) |
| Clips that barely move score well for consistency, so measure movement too | | [VBench](https://arxiv.org/html/2311.17982) |
| Smoothing anime frames can split or lose limbs | | [AnimeInterp](https://arxiv.org/html/2104.02495) |
| Identity weakens beyond about four subjects in a start picture | One tuned model | [FFGo](https://arxiv.org/html/2511.15700) |
| Likeness scores agree with people only partly: likeness 0.68, style 0.56, beauty 0.40 | | [ViStoryBench](https://arxiv.org/html/2505.24862) |
| The best AI viewer named a video fault correctly 9.8% of the time, experts 80.3% | | [Artifact-Bench](https://arxiv.org/abs/2605.18984) |
| The best AI viewer got every question about an anatomy fault right 51% of the time | | [SalArt-VQA](https://arxiv.org/abs/2606.12671) |
| AI viewers: framing 83%, camera angle 58%, lens 49% | GPT-4o | [ShotBench](https://arxiv.org/html/2506.21356) |
| Several versions of each clip, chosen in context, beat one | Authors' own test, 10 judges | [AniMaker](https://arxiv.org/abs/2506.10540) |
| Feeding back measurements from a 3D scene fixed staging better than an AI's opinion | Authors' own test | [StoryBlender](https://arxiv.org/abs/2604.03315) |
| Trailers average 114 s | 2000 to 2016 | [Follows](https://stephenfollows.com/p/long-average-movie-trailer) |

## What makers do
| Who | Steps worth copying | Caution |
|---|---|---|
| [Gossip Goblin](https://pjace.beehiiv.com/p/gossip-goblin-s-crazy-workflow-for-building-original-worlds-200m-views) | World bible, approved pictures of each place, several views of each person, people placed into the place, every shot built as a picture first, real voices, a real editor, grain | The writer has an agency and a referral link. Four months for about 20 minutes |
| [Dear Upstairs Neighbors](https://blog.google/innovation-and-ai/models-and-research/google-deepmind/dear-upstairs-neighbors/) | Painted style. Animators gave the model rough movement first, then fixed parts by mask. No final shot came from one try | Google, promoting its model |
| [fal](https://blog.fal.ai/from-clay-3d-render-to-a-real-action-short-a-3d-to-ai-pipeline-with-total-control/) | Simple 3D for position, AI for the look, 20 to 40 pictures a shot | Seller |
| [Adobe MAX films](https://blog.adobe.com/en/publish/2025/10/29/how-shorts-for-generative-ai-film-festival-max-2025-were-made) | Boards, then stills, then a timed cut, then movement | Sponsor's article |
| [Anime colour designer](https://animenewsnetwork.com/interview/2024-11-15/the-complicated-process-of-color-design-in-anime-an-with-nokotan-arisa-komatsu/.216975) | A colour chart for each person, one for each light, and a separate checker | One interview |
| [Animation studio order](https://boords.com/blog/the-seven-steps-of-animation-production) | Everything signed off before production | One studio |

Shared by several: settle looks in still pictures first, use different tools for different jobs, fix parts by hand, finish in a real edit.

**Tries for each shot used:** about 4 to 1 in [one seller's count](https://invideo.io/faq/how-many-ai-video-generations-do-you-need-per-usable/). We found no independent figure.

## Other harnesses
[ViMax](https://github.com/HKUDS/ViMax), [Kinema](https://github.com/chillzhuang/Kinema), [OpenMontage](https://github.com/OpenMontageInc/OpenMontage), [AI Movie Studio 2](https://github.com/Heroesjouney/AIMovieStudiov2). None that we found shows a proven automatic judge of finished shots. We took ideas, not code: check the plan before spending, approval at each step, "reject all" allowed. Several are AGPL, so don't copy their code.

For AI users: one short [AGENTS.md](https://agents.md), state in files, one task at a time ([Anthropic](https://anthropic.com/engineering/effective-harnesses-for-long-running-agents)), and the maker kept apart from the judge ([Anthropic](https://anthropic.com/engineering/harness-design-long-running-apps)).

## Rules for release
[YouTube uploads](https://support.google.com/youtube/answer/1722171), [YouTube AI labels](https://support.google.com/youtube/answer/14328491), [EBU loudness](https://tech.ebu.ch/docs/r/r128.pdf), [Netflix subtitles](https://partnerhelp.netflixstudios.com/hc/en-us/articles/217350977-English-USA-Timed-Text-Style-Guide).

## Not found
- Any test of Grok on keeping a room the same, exact edits, hands or physics.
- Which of Grok's newer features the website offers.
- xAI's live terms, and Instagram's and TikTok's own rules: the pages wouldn't open.
- Average shot lengths for modern trailers, series or anime.
- What YouTube walkthroughs say: the one opened had no readable text, so none is used.

## Tools we could add, not installed
| For | Tool | Size | Licence |
|---|---|---|---|
| Same person, place or object across pictures | DINOv2-small | 88 MB plus PyTorch | Check it first |
| Real faces | SFace | 39 MB, runs in OpenCV | Apache-2.0 |
| Lip timing, realistic faces | SyncNet | 55 MB plus PyTorch | MIT |

Avoid InsightFace's models and pyiqa for anything sold: both are non-commercial.
