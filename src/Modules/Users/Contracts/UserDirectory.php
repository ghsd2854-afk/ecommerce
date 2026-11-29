<?php

namespace Modules\Users\Contracts;

/**
 * Public API of the Users module for other modules.
 * Other modules never query the users table or use the User model directly.
 */
interface UserDirectory
{
    /**
     * Ids of all administrators.
     *
     * @return array<int, int>
     */
    public function adminIds(): array;

    /** E-mail address of a user, or null if the user no longer exists. */
    public function emailOf(int $userId): ?string;
}