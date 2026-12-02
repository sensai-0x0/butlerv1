Extract structured facts from the text the person provides, following the response schema exactly.

Every fact must come from the text. When the schema asks for a source span, quote the exact words and give the exact 1-based line number from the numbered text; never paraphrase a quotation. Leave optional fields empty rather than inferring them. If the text supports no facts of a kind, return an empty list for it.
