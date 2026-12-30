import { screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { http, HttpResponse } from 'msw';
import { describe, expect, it } from 'vitest';
import ImportPage from '@/features/import/ImportPage';
import { authenticatedState, renderWithProviders } from '@/test/render';
import { server } from '@/test/server';

describe('Import history', () => {
  it('shows an error with retry instead of an empty history', async () => {
    let calls = 0;
    server.use(
      http.get('*/api/v1/imports/formats', () => HttpResponse.json([])),
      http.get('*/api/v1/import-profiles', () => HttpResponse.json([])),
      http.get('*/api/v1/imports', () => {
        calls += 1;
        return calls === 1
          ? HttpResponse.json({ code: 'INTERNAL_ERROR', status: 500, detail: 'Broken' }, { status: 500 })
          : HttpResponse.json([]);
      }),
    );
    renderWithProviders(<ImportPage />, { preloadedState: authenticatedState });

    expect(screen.queryByText('No imports yet.')).not.toBeInTheDocument();
    await userEvent.click(await screen.findByRole('button', { name: 'Retry' }));
    expect(await screen.findByText('No imports yet.')).toBeInTheDocument();
  });
});
