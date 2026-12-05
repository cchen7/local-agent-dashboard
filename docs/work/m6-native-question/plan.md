# M6 I3 — Native question and answer draft

Branch: `feature/m6-native-question` · SPEC §19, ISL-30, ISL-81/82.

Present a normalized question sequence with single and multiple choices,
option descriptions, Other text and previous/next steps. No default
choice. Return advances or prepares a local answer; number keys select
available choices in an explicitly opened keyboard preview. The native
text field may take key focus only while editing an explicit Other
answer. A short viewport keeps the title and actions or shows a summary.
Project data and answer text are ephemeral; nothing is sent to an agent.

Verify the signed, opt-in SyntheticQA preview with genuine pointer and
keyboard interactions: separate ABC and Apple Pinyin runs, restored input
source, scoped focus, short viewport and release fixture exclusion.
Production request mapping, delivery and blocking hooks are gated by
the client evidence. Obtain independent review of the final SHA.
