def supervisor_investigate(seed_type: str, seed_value: str, max_depth: int = 2):
    queue = [(seed_type, seed_value, 0)]
    seen = set()

    while queue:
        entity_type, value, depth = queue.pop(0)
        if (entity_type, value) in seen or depth > max_depth:
            continue
        seen.add((entity_type, value))

        # 1. Pull the right tool dynamically from the compact arrays
        tiers = ["passive"] if entity_type == "domain" else ["semi_passive"]
        candidates = find_tools(entity_type, allowed_tiers=tiers, speed="fast" if entity_type == "username" else None)
        if not candidates:
            continue

        # 2. Hydrate full command spec only when needed (enforces supervisor role)
        tool_id = candidates[0]
        spec = hydrate_tool(tool_id, caller_role="supervisor")

        # 3. Execute skill and read standardized summary.json
        summary = run_skill(spec, target=value)

        # 4. Escalate username triage (sherlock) -> deep (maigret) if hits warrant it
        if tool_id == "sherlock" and len(summary["confirmed_profiles"]) >= 2:
            deep_spec = hydrate_tool("maigret", caller_role="supervisor")
            summary = run_skill(deep_spec, target=value)

        # 5. Compose into next skill via pivot_leads
        for handle in summary["pivot_leads"].get("candidate_usernames", []):
            queue.append(("username", handle, depth + 1))
        for email in summary["pivot_leads"].get("emails", []):
            queue.append(("email", email, depth + 1))
        for domain in summary["pivot_leads"].get("custom_domains", []):
            queue.append(("domain", domain, depth + 1))
