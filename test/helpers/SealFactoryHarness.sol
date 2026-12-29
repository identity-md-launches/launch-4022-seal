// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Seal} from "../../src/Seal.sol";

/// @dev Test-only fixture for immediate-caller minting and factory distributions.
/// This is not the production launch factory and is not a deployment artifact.
contract SealFactoryHarness {
    function deploy(bytes32 salt) external returns (Seal) {
        return new Seal{salt: salt}();
    }

    function move(Seal token, address to, uint256 amount) external returns (bool) {
        return token.transfer(to, amount);
    }
}
