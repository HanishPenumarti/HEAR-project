# HEAR project prompts

## Claude Code

- *Cluster probe* — Now I want you to tell me what to do if I want to find out if my cluster is using in-network computing (INC) or not.
- start doing it. You do the probe, find out whatever you need to know, then start building the code for the reproduction. Now, I'm giving you permission to connect to the cluster yourself. The credentials are in credentials.txt. I don't want you to read them, but you only have to use them directly and connect to the cluster with that, and only work in the directory that is mentioned in credentials.txt. Also, after u think the code is ready, run the code and show me the results of the reproduction.
- *Split-MPI controls at 2, 4 and 8 ranks* — do it, and don't return to me until the job is done
- I will sleep now and check in the morning: in the mean time, I want you to try to redo ALL the experiments the paper does, with this new library. Basically the same thing u did last time, do again. After everything finishes, analyze results concisely and give me that 9 row table again. No need to re run correctness and float precision though
- Now that our plain MPI also does well on large messages, I want you to stop using pipelining unless the paper uses it. does that make sense?
- Let's do that. Use 4 nodes, one rank on each, and do HEAR on a huge block of data. Compare the benefit of parallelization. First use only one core per node, then use 5, then 10, then all 20. Report all results back
- update the README and dashboard with the new results

## Codex

- I want clang output of all the experiments in the paper. Don't return to me until all the jobs are done