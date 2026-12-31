# The default line tax offer

Companion to CLAUDE.md § Forms. The rule lives there; this doc carries when the editor of a billing document offers to put the company's default tax on lines that have none, and when it stays quiet.

## A line typed by hand is offered the default tax, never given it

With tax rates on lines only (Settings → Tax Settings: Line Item Tax Rates on, Invoice Tax Rates off, Automatic Taxes off), the Default Tax Rate there is a line's. A picked product with no tax of its own takes it (`defaultItemTaxes`, as React's `useResolveInputField` → `onProductChange` does). A line typed by hand takes nothing, in React and here, and users sent documents without tax (invoiceninja#13241, #10123).

Filling it in as the line is typed would tax lines that are untaxed on purpose, so the editor says so and offers: "2 lines have no tax" with "Add VAT 20%". One tap taxes those lines and no other. A save never waits on it.

- The row is `DefaultLineTaxOffer` (`billing_shared/edit/default_line_tax_offer.dart`), under the table on the desktop and pinned under the Items tab on a phone or tablet, where a long list would hide it. All five documents have it.
- Which lines is `untaxedLineIndexes` (`lib/domain/billing/untaxed_lines.dart`), kept by the view model while the line list is the same object, so typing in another field scans nothing.
- The tax is `defaultTaxTiers` over the settings the form already resolved (`createCascade` / `editCascade`): the client's own, its group's, else the company's. A purchase order's is the company's. Every rate that is on and has a default is filled; a named 0% is a chosen tax.

Pinned by `untaxed_lines_test` and `default_line_tax_offer_test`.

## What it leaves alone

- Every case where the server would undo it on save. A tax-exempt client or vendor: `InvoiceItemSum` zeroes the line taxes, going by the client first (`$invoice->client ?? $invoice->vendor`), so a purchase order is asked about both, and a party not on the device yet is not assumed taxable. Automatic Taxes (`calculate_taxes`), which writes each line's tax from its own rules. QuickBooks' automatic sales tax (`quickbooks.settings.automatic_taxes`), whose answer `AstTaxResponseProcessor` puts over an invoice's lines.
- A document with a tax of its own from before document taxes were turned off, a deleted document, a locked invoice.
- A line with neither a price nor a description. A product name alone is not enough: the Item cell commits what is typed while looking for a product, which then brings its own tax. A heading (no price, no quantity) prints no money.
- A line whose tax category says how it is taxed: exempt, reduced, override, zero-rated, reverse charge, intra-community (`Product::PRODUCT_TYPE_*`). Reduced too: the default is the standard rate.
- Expense and fee lines, which carry the tax they were made with.
- On a saved document, every line still as it was saved. Old untaxed documents say nothing, and a tap can only tax a line the user added or changed.
- A document it was dismissed on, for as long as its form is open (`formUiState`, so a stay-in-editor Save keeps it).

Every condition is a setting the server stores already. The offer adds none, and nothing about it outlives the open form.

## It is always in the tree

It appears while a line is being typed. It draws nothing until then but is always there: the company and the client are loaded already, and no wrapper around the editor comes and goes, which would remount the field being typed in (docs/form-fields.md). It is a live region: a screen reader hears it without focus moving. Adding the tax commits a cell edit still inside its pause first (`flushPendingEdits`), as opening the picker does.
